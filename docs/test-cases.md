# Test cases

What I ran on the lab and what happened. Environment: Rancher on single-node RKE2 v1.36.6 (t3.xlarge, Ubuntu), downstream custom cluster `lab1` on one t3.large node, ap-south-1.

| ID | Test | Result |
|---|---|---|
| TC-01 | Install RKE2 + cert-manager + Rancher, reach the UI | Pass after fixes (TC-02, TC-03) |
| TC-02 | Rancher pod evicted - node disk pressure | Found and fixed |
| TC-03 | Ingress not serving after the eviction | Found and fixed |
| TC-04 | Create custom RKE2 cluster from Rancher and register a node | Pass |
| TC-05 | etcd snapshot and restore on downstream cluster | Pass |
| TC-06 | RKE2 upgraded on the node outside Rancher (drift) | Recovered via snapshot restore |

---

## TC-01 Rancher install

**Steps**
1. RKE2 server on the EC2 node, `tls-san` set to the public IP
2. Helm, cert-manager (`crds.enabled=true`)
3. Rancher chart with `hostname=<ip>.sslip.io`, `replicas=1`, bootstrap password
4. Open `https://<ip>.sslip.io`

**Expected:** `rancher` pod 1/1, UI loads, login with bootstrap password works.

**Result:** first attempt failed. Pod went to Error, its replacement stayed Pending, and the UI wasn't reachable. Root causes are TC-02 and TC-03. After fixing both the UI came up and login worked.

---

## TC-02 Rancher pod evicted (disk pressure)

**Symptom**
```
rancher-xxx   0/1   Pending
rancher-yyy   0/1   Error     1 (33s ago)
```
`kubectl logs` returned `unable to retrieve container logs`. The container was already gone.

**Investigation**
```bash
kubectl get events -n cattle-system --sort-by=.lastTimestamp
```
```
Evicted   The node was low on resource: ephemeral-storage ...
          Container rancher was using 763232Ki, request is 0 ...
Unhealthy Startup probe failed: ... connect: connection refused
```
The Pending pod's events showed `1 node(s) had untolerated taint(s)`:
```bash
kubectl get node -o jsonpath='{.items[0].spec.taints}'
# [{"effect":"NoSchedule","key":"node.kubernetes.io/disk-pressure",...}]
```

**Root cause:** 8 GB root volume. RKE2 + cert-manager + Rancher images filled it past the kubelet eviction threshold. The startup probe failure was only a side effect of the eviction.

**Fix**
1. EC2 > Volumes > Modify volume, grew it online (8 -> 24 GB)
2. On the node:
   ```bash
   growpart /dev/nvme0n1 1
   resize2fs /dev/nvme0n1p1
   df -h /
   ```
3. Taint stayed for a few minutes after the resize (the kubelet doesn't clear pressure immediately). Waited, then it cleared and the Pending pod scheduled.
4. Cleaned up failed pods: `kubectl delete pod -n cattle-system --field-selector=status.phase=Failed`

**Prevention:** 50 GB root volume in the Terraform.

---

## TC-03 Ingress not serving after eviction

**Symptom:** Rancher pod 1/1 Running, but `curl -kI https://<ip>.sslip.io` got connection refused in ~2 ms. Ingress showed class `traefik` and no address.

**Investigation**
```bash
kubectl get ingressclass                      # traefik (default)
kubectl get pods -n kube-system | grep traefik
# rke2-traefik-xxxxx   0/1   ContainerStatusUnknown
ss -tlnp | grep -E ':80 |:443 '              # nothing
curl -kI --resolve <host>:443:127.0.0.1 https://<host>   # refused locally too
```
Testing with `--resolve` against 127.0.0.1 ruled out the SG and public IP. The problem was on the node.

**Root cause:** the Traefik DaemonSet pod was evicted in the same disk pressure event and never came back. Nothing was listening on 80/443. Its age matched the eviction time.

Separately, the ingress class had to be set explicitly. This RKE2 version ships Traefik as the default, so I set `ingress.ingressClassName=traefik` with `helm upgrade --reuse-values`.

**Fix**
```bash
kubectl get pods -A | grep -vE 'Running|Completed'
kubectl delete pods -A --field-selector=status.phase=Failed
kubectl delete pod -n kube-system rke2-traefik-xxxxx
```
DaemonSet recreated Traefik, ports 80/443 came up, UI loaded from my laptop.

**Takeaway:** after any node pressure event check every namespace. System pods get evicted too.

---

## TC-04 Custom downstream cluster

**Steps**
1. Cluster Management > Create > Custom, name `lab1`, RKE2 v1.36.6
2. Registration command with etcd, controlplane and worker ticked (single node, needs all three)
3. Ran it on a second EC2 instance (t3.large)

**Checks**
- Cluster Management: `lab1` went Provisioning -> Updating -> Active
- On the node:
  ```bash
  systemctl status rancher-system-agent   # installed by the registration command
  systemctl status rke2-server            # installed by the agent from Rancher's plan
  kubectl get nodes                       # only this node, separate cluster
  kubectl get pods -n cattle-system       # cattle-cluster-agent Running
  ```
- On the Rancher server:
  ```bash
  kubectl get clusters.provisioning.cattle.io -n fleet-default
  kubectl get machines -n fleet-default
  kubectl get clusters.management.cattle.io   # local + c-m-xxxxx
  ```

**Result:** Pass.

Note: `rancher-system-agent` applies plans (installs/configures RKE2). `cattle-cluster-agent` runs inside the cluster and keeps the tunnel back to Rancher.

---

## TC-05 etcd snapshot and restore

**Steps**
1. On `lab1`: `kubectl create deployment snaptest --image=nginx`
2. Cluster Management > lab1 > Snapshots > Snapshot Now
3. `kubectl delete deploy snaptest`
4. Snapshots > restore the snapshot, option "Only etcd"
5. Wait for Updating -> Active, `kubectl get deploy snaptest`

Also tried the CLI on the server node:
```bash
rke2 etcd-snapshot save --name manual-test
rke2 etcd-snapshot list
ls -lh /var/lib/rancher/rke2/server/db/snapshots/
```

**Result:** Pass, deployment came back after the restore.

Notes:
- On a Rancher-managed cluster restore through Rancher. `rke2 server --cluster-reset --cluster-reset-restore-path=...` is for standalone RKE2. Doing it by hand here would leave Rancher out of sync.
- Local snapshots are lost with the node. S3 is on the to-do list.
- etcd snapshots cover cluster objects, not PV data.

---

## TC-06 Out-of-band RKE2 upgrade (drift)

Simulating someone upgrading a node over SSH instead of through Rancher.

**Steps**
1. Took an etcd snapshot of `lab1` first
2. Checked versions:
   ```bash
   rke2 --version     # v1.36.6+rke2r1
   curl -s https://update.rke2.io/v1-release/channels | jq -r '.data[] | "\(.id)\t\(.latest)"'
   # stable v1.36.6+rke2r1, latest v1.37.2+rke2r1
   ```
3. Upgraded by hand on the node:
   ```bash
   curl -sfL https://get.rke2.io | INSTALL_RKE2_VERSION=v1.37.2+rke2r1 sh -
   systemctl restart rke2-server
   ```

**What Rancher showed**
- Node version in Explore > Nodes: v1.37.2
- Edit Config still showed v1.36.6
- Cluster conditions:
  ```
  Provisioned  Unknown  [Waiting] configuring bootstrap node(s) custom-xxxx: waiting for kubelet to update
  Ready        Unknown  [Waiting] configuring bootstrap node(s) custom-xxxx: waiting for kubelet to update
  ```
There's no "drift" label. It shows up as the cluster stuck waiting because the kubelet version doesn't match the plan.

Confirmed from the Rancher server:
```bash
kubectl get clusters.provisioning.cattle.io -n fleet-default lab1 \
  -o jsonpath='{.spec.kubernetesVersion}'     # v1.36.6+rke2r1
```

**Fix:** restored the snapshot from step 1 with "Kubernetes version and etcd". That brought the node back to v1.36.6 together with matching etcd data. Cluster went back to Active.

Two other ways this could have gone:
- If the new version is in Rancher's supported list, set it in Edit Config so Rancher's desired state catches up with the node
- Never downgrade the binary by hand. Kubernetes doesn't support downgrades and etcd data from a newer version may not work on an older one

**Takeaway:** for Rancher-managed clusters, Rancher (or Terraform through the rancher2 provider) is the only place versions and RKE2 config get changed. Snapshot before any change.
