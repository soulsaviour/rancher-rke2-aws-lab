# rancher-rke2-aws-lab

Lab setup I built to get hands-on with Rancher and RKE2 on AWS. My production Kubernetes work has been on EKS, so I wanted to go through the Rancher side myself end to end: install it on RKE2, bring up a downstream cluster through Rancher, take and restore etcd snapshots, and see what happens when someone changes a node behind Rancher's back.

I did the whole thing by hand first (and broke a few things on the way), then wrote this Terraform so it can be rebuilt from scratch. What I tested and what went wrong is in [docs/test-cases.md](docs/test-cases.md).

This is a lab. Single node clusters, self-signed certs, public IPs. Don't run it like this in production.

## What gets created

```
           my IP: 22, 80, 443, 6443
                     |
   +-----------------v------------------+
   |  rancher-server   (t3.xlarge)      |
   |  RKE2 + Traefik                    |
   |  cert-manager, Rancher  -> "local" |
   +-----------------^------------------+
                     | 443 (system-agent, cattle-cluster-agent)
   +-----------------+------------------+
   |  lab1 node        (t3.large)       |
   |  RKE2 installed by Rancher         |
   |  etcd + controlplane + worker      |
   +------------------------------------+
```

- VPC, one public subnet, IGW, security group
- Elastic IPs for both nodes. Rancher's hostname is `<eip>.sslip.io`, so the IP must not change on stop/start
- `rancher-server`: RKE2 installed from user data, then cert-manager and Rancher with Helm. This is Rancher's `local` cluster
- Rancher first login done with the `rancher2` provider (bootstrap password -> real admin password)
- A custom RKE2 cluster `lab1` created in Rancher, with scheduled etcd snapshots
- The `lab1` EC2 node runs the registration command on boot with all three roles

## Files

| file | what's in it |
|---|---|
| `network.tf` | VPC, subnet, routing, SG rules |
| `compute.tf` | AMI lookup, EIPs, both instances |
| `rancher.tf` | wait for Rancher, bootstrap, downstream cluster |
| `templates/rancher-server.sh.tftpl` | RKE2 -> helm -> cert-manager -> Rancher |
| `templates/downstream-node.sh.tftpl` | waits for Rancher, runs the registration command |

## Usage

Needs Terraform >= 1.5, an AWS profile, an existing key pair, and `bash` + `curl` locally (used to wait for Rancher).

```bash
cp terraform.tfvars.example terraform.tfvars
# set allowed_cidr (curl -s https://checkip.amazonaws.com), key_name, passwords

terraform init
terraform apply
```

Apply takes around 20 minutes. Most of it is the server's user data, Terraform just polls `/ping` until Rancher answers. If it times out:

```bash
ssh ubuntu@<rancher_server_ip>
sudo tail -f /var/log/rancher-bootstrap.log
```

After that, `lab1` shows up in Cluster Management and takes another 5-10 min to go Active. Progress is in the cluster's Provisioning Log tab, or on the node:

```bash
sudo journalctl -u rancher-system-agent -f
sudo tail -f /var/log/rancher-register.log
```

kubectl on either node:

```bash
sudo -i
export PATH=$PATH:/var/lib/rancher/rke2/bin KUBECONFIG=/etc/rancher/rke2/rke2.yaml
kubectl get nodes
```

## Things I ran into

These are all in the test cases doc in more detail. Short version, and how the Terraform handles each:

- **Root disk too small.** The first server had the 8 GB default volume. Once the Rancher images were pulled the kubelet hit its ephemeral-storage threshold, evicted Rancher and tainted the node with `disk-pressure`. Grew the EBS volume online (`growpart` + `resize2fs`). Default here is 50 GB.
- **Ingress controller dead after the eviction.** Disk was fixed and Rancher was running, but nothing listened on 80/443. `rke2-traefik` had been evicted too and was sitting in `ContainerStatusUnknown`. Deleting the failed pods let the DaemonSet recreate it. Lesson: after node pressure, check `kubectl get pods -A`, not just the app you care about.
- **Ingress class.** This RKE2 version ships Traefik, not ingress-nginx. The Rancher chart gets `ingress.ingressClassName=traefik`, and the script waits for the ingress class to exist before installing Rancher.
- **Agents reach Rancher on its public IP.** The registration command and `cattle-cluster-agent` connect to the sslip.io hostname, so traffic comes from the node's public IP and a self-referencing SG rule doesn't cover it. There is an explicit 443 rule from each EIP.
- **Out-of-band RKE2 upgrade.** Upgrading `lab1` by hand left the cluster stuck on `waiting for kubelet to update`. Fixed by restoring an etcd snapshot. Details in TC-06.

## Versions

Tested with RKE2 `v1.36.6+rke2r1` for both clusters. Rancher and cert-manager charts default to latest. Pin `rancher_chart_version` and check the Rancher support matrix before changing the RKE2 version, the chart refuses to install on an unsupported Kubernetes version.

## Security notes

Fine for a lab, not otherwise:

- Rancher uses its own self-signed CA, so the providers run with `insecure = true` and the node uses the `--insecure` registration command
- the bootstrap password is in the server's user data (it's replaced on first login, but still)
- state contains the admin token, keep it local or in an encrypted backend

## Teardown

```bash
terraform destroy
```

Roughly $0.25-0.30/hr for both instances in ap-south-1 plus the EIPs. Destroy it, or at least stop the instances, when not using it.

## Not done yet

- HA Rancher (3 server nodes behind an NLB)
- etcd snapshots to S3 instead of local disk
- Rancher Backups operator
- Projects / RBAC in Terraform
- Monitoring and Fleet
