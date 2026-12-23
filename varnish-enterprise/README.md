# varnish-enterprise

Please see https://docs.varnish-software.com/varnish-helm/varnish-enterprise/ for documentation.

## Testing a release

To check that Varnish answers through its Service, once its Pods are ready:

```
helm test release-name
```

This starts a Pod named `release-name-varnish-enterprise-test-connection` that requests `/` through the Service, for about a minute, and passes on any HTTP response. Three things to know about it:

- It runs `curl` from `server.image` with the `server.resources`, `server.nodeSelector` and `server.tolerations` of the Varnish Pods. Where the Varnish Pods request most of a node, there may be no room left for it: it then stays `Pending` until `helm test` times out.
- With `server.networkPolicy.enabled` and `server.networkPolicy.allowIngress: false`, the NetworkPolicy does not let it in. Add a rule to `server.networkPolicy.extraIngress` for the Pods labelled `app.kubernetes.io/component: test-connection`.
- `helm template` prints it with the other manifests. Pass `--skip-tests` when this output is applied as is, with `kubectl apply` for example.
