# Help

### FAQ

I tried several times the vm provision with different configurations forcing me to apply / destroy the stack several times. However, now I can't access the url with a **dns error** ?

It is probably the dns cache that returns the ip entry of an old vm because the time to live has not yet expired. For that in chrome we must clean this cache to make as if we had never been on the site.
In Chrome, open `chrome://net-internals/#dns`, click "Clear host cache" and try again.

Also you can use a global flush cache if it still doesn't work:
 
- [for google dns](https://developers.google.com/speed/public-dns/cache?hl=fr)
- [for cloudflare dns](https://1.1.1.1/purge-cache/)

> For real world testing, it's best to use different `dex_hostname` and `paas_hostname` entries that you don't use for one environment (staging or production).

### Kubernetes on Vscode

Log in first — Dex OIDC is the only kube login method. Never copy the node's
admin kubeconfig (`/etc/rancher/rke2/rke2.yaml`): it bypasses Dex.

```sh
make login                 # or, from the wrapper: nix run github:loic-roux-404/plateforme#paas -- login
eval "$(make login)"       # applies the printed kubectl setup command
```

If you don't have kubectl locally:

- [For mac](https://kubernetes.io/docs/tasks/tools/install-kubectl-macos/)
- [For Wsl / Linux](https://kubernetes.io/docs/tasks/tools/install-kubectl-linux/)

Then check with `kubectl cluster-info`.

Point the VS Code Kubernetes extension at the generated kubeconfig
(default `~/.kube/config`; show your home path with `cd ~ && pwd && cd -`):

```json
"vs-kubernetes": {
    "vs-kubernetes.knownKubeconfigs": [
        "<path-to-home>/.kube/config"
    ],
    "vs-kubernetes.kubeconfig": "<path-to-home>/.kube/config"
}
```

You now control the cluster from VS Code with your Dex identity. Reuse this
configuration in your application repositories.


### Terragrunt cache download issues

```
 error downloading 'file:///Users/loic/github.com/loic-roux-404/k3s-paas': open ../../../../../../.terragrunt-cache/Z69vkGsFyePH0e_F_c6nMmeBn8M/cyRBXgCPjBPxdp5zNnk4giC1NbU/result/Library/.terragrunt-source-manifest: permission denied
```

You've just initialized your nix darwin environment and `result/` folder is owned by root. You can delete this folder or force rights on `$USER` to fix this.

### Known operational snags

- **Network-layer applies restart RKE2**: edits under `terragrunt/network/<env>`
  trigger a long rke2-server restart — the cluster is briefly down. Some NixOS
  generation changes refuse a live switch and reboot the node instead
  (handled automatically by the deploy module, ~5 min downtime).
- **CoreDNS rollout deadlock (single node)**: a CoreDNS change leaves the new
  pod `Pending` (anti-affinity) and the old one stuck `Terminating`; cluster
  DNS then refuses connections. Fix:
  `kubectl delete pod -n kube-system <old-coredns-pod> --force --grace-period=0`.
- **Stuck longhorn-manager blocks every PVC operation**: the manager pod hangs
  `Terminating`, its admission webhook has no endpoints, PVC deletes hang and
  helm installs time out. Fix: force-delete the manager pod (the daemonset
  recreates it), clear stale PVC finalizers, `helm uninstall` any
  `pending-install` release, then re-apply.
- **Local VM is small (~6 GiB RAM, 24 GiB disk)**: check headroom before an
  apps apply (`nix run github:loic-roux-404/plateforme#paas -- ssh local free -m`, `df -h /`). Prune when low: delete
  non-Running pods, `crictl rmi --prune` on the node
  (`--runtime-endpoint unix:///run/k3s/containerd/containerd.sock`), then
  `sudo fstrim -a`. Never grow the VM disk. See [8. Apps](8-apps.md).
- **Mesh URLs stop resolving / fake certificate**: the Mac's NetBird session
  expired (reboot stops it). Fix: `sudo netbird up`. Full table:
  [5. NetBird admin access](5-mesh-access.md).

## Sources

- [coredns wildcard](https://mac-blog.org.ua/kubernetes-coredns-wildcard-ingress/)
