# Varnish Cache Helm Chart

[Varnish Cache](https://varnish-cache.org/intro/index.html) is a high-performance web application accelerator (also known as a caching HTTP reverse proxy).

This repository provides an easy way to install Varnish Cache on Kubernetes using [Helm](https://helm.sh/).

For Varnish Enterprise customers, please see [Varnish Enterprise Helm Chart](https://docs.varnish-software.com/varnish-helm/varnish-enterprise/).

## Usage

The chart requires Kubernetes 1.23 or later.

To install the chart as `release-name` in the current namespace:

```
helm install release-name oci://registry-1.docker.io/varnish/varnish-cache
```

To check that Varnish answers through its Service, once its Pods are ready:

```
helm test release-name
```

This starts a Pod named `release-name-varnish-cache-test-connection` that requests `/` through the Service, for about a minute, and passes on any HTTP response. Three things to know about it:

- It runs `curl` from `server.image` with the `server.resources`, `server.nodeSelector` and `server.tolerations` of the Varnish Pods. Where the Varnish Pods request most of a node, there may be no room left for it: it then stays `Pending` until `helm test` times out.
- With `server.networkPolicy.enabled` and `server.networkPolicy.allowIngress: false`, the NetworkPolicy does not let it in. Add a rule to `server.networkPolicy.extraIngress` for the Pods labelled `app.kubernetes.io/component: test-connection`.
- `helm template` prints it with the other manifests. Pass `--skip-tests` when this output is applied as is, with `kubectl apply` for example.

### Configuring

To configure a Helm chart, create `values.yaml` to override the default values:

```yaml
---
server:
  replicas: 3
```

Then install or upgrade using the overridden values, e.g.:

```
helm upgrade -f values.yaml release-name oci://registry-1.docker.io/varnish/varnish-cache
```

Varnish Cache Helm Chart is designed to be highly configurable while requiring minimal configuration for common operations. Listed below are the common configurations for a Varnish Cache deployment. For a full list of configurations, see the **Configurations** section below.

#### Changing the default VCL

Varnish Cache Helm Chart does not provide any VCL by default. Instead, it uses the default VCL located at `/etc/varnish/default.vcl` provided within the Docker image. From varnish:7.5.0 onward, it is possible to configure the default backend via an environment variable:

```yaml
server:
  extraEnvs:
    VARNISH_BACKEND_HOST: "localhost"
    VARNISH_BACKEND_PORT: "8080"
```

If a more advanced customization is required, it is also possible to override the default VCL with `server.vclConfig`:

```yaml
---
server:
  vclConfig: |
    vcl 4.1;

    backend default {
      .host = "example.default.svc.cluster.local";
      .port = "8080";
    }

    sub vcl_backend_fetch {
      set bereq.http.Host = "www.example.com";
    }
```

#### Workload types

Varnish Cache Helm Chart supports deploying with the following workload types by modifying `server.kind` variable with the respective values:

- `Deployment` for general use-case of Varnish Cache
- `StatefulSet` for Varnish Cache deployment where persistency is needed
- `DaemonSet` for ensuring Varnish Cache is run on every node

#### Extra listens and extra services

Varnish Cache Helm Chart supports deploying Varnish Cache with custom ports. For example, opening another HTTP port with `PROXY` protocol support for integration with an upstream Load Balancer. To do so, configures `server.extraListens` and `server.service.extraServices` respectively:

```yaml
---
server:
  extraListens:
    - name: proxy
      port: 8088
      proto: "PROXY"

  service:
    extraServices:
      - name: proxy
        targetPort: 8088
        port: 8088
```

Setting `server.extraListens` will configure both the Varnish Cache and the Pod template to expose the given ports.

#### Using external ConfigMap

Often, it may be preferable to have VCL deployed as a ConfigMap in a separate Kubernetes deployment. In this case, configure `server.vclConfig`, `server.extraVolumes`, and `server.extraVolumeMounts` accordingly:

```yaml
---
server:
  vclConfig: ""  # It is necessary to unset this value to override default.vcl

  extraVolumes:
    - name: external
      configMap:
        name: external-vcl

  extraVolumeMounts:
    - name: external
      mountPath: /etc/varnish/default.vcl
      subPath: default.vcl
```

In the case where `server.vclConfigPath` was configured to any value apart from the default, `mountPath` also needed to be changed to match that value.

#### Serving multiple domains

To serve multiple domains with Varnish Cache, it is highly recommended to [use multiple VCL files and use cmdfile to load them](https://varnish-cache.org/docs/trunk/users-guide/vcl-separate.html). To do this with Varnish Cache Helm Chart, set `server.cmdfileConfig`, and `server.vclConfigs` accordingly:

```yaml
---
server:
  vclConfigs:
    # We need an entrypoint VCL separately from default.vcl (which is now used as a fallback VCL)
    main.vcl: |
      vcl 4.1

      import std;

      sub vcl_recv {
        set req.http.host = std.tolower(req.http.host);
        if (req.http.host ~ "(^|\.)example\.com(\:[0-9]+)?$") {
          return (vcl(label_example));
        } elseif (req.http.host ~ "(^|\.)home\.arpa(\:[0-9]+)?$") {
          return (vcl(label_home));
        }
      }

    # Define VCL for each domains
    example.vcl: |
      # ...

    home.vcl: |
      # ...

  cmdfileConfig: |
    vcl.load vcl_example /etc/varnish/example.vcl
    vcl.label label_example
    vcl.load vcl_home /etc/varnish/home.vcl
    vcl.label label_home
    vcl.load vcl_main /etc/varnish/main.vcl
    vcl.use vcl_main
```

Instead of using `server.vclConfigs`, it is also possible to use external VCL for each domains by adapting the configuration from _Using external ConfigMap_ section:

```yaml
---
server:
  # ...omit...

  extraVolumes:
    - name: example
      configMap:
        name: example-vcl

    - name: home
      configMap:
        name: home-vcl

  extraVolumeMounts:
    - name: example
      mountPath: /etc/varnish/example.vcl
      subPath: example.vcl

    - name: home
      mountPath: /etc/varnish/home.vcl
      subPath: home.vcl
```

#### Using as a subchart

`varnish-cache` and `varnish-enterprise` share their named templates (`varnish-common.*`), and Helm keeps only one definition per template name. When both are dependencies of the same parent chart, depend on the same version of both: the two charts are always released together from the same sources, with the same version.

### Upgrading

#### To 1.12.0: the varnishd secret is generated in the Pod

`server.secret`, `server.secretFrom` and `server.secretFile` are removed. They are ignored when still set, and the Secret the chart created for `server.secret` and `server.secretFile` is deleted by the upgrade. A Secret referenced by `server.secretFrom` is left alone, and is no longer mounted.

An init container now generates a secret per Pod at `/etc/varnish/shared/secret`, and varnishd always starts with `-S /etc/varnish/shared/secret`. The secret is regenerated when the Pod is recreated, and kept when a container restarts.

This changes the Pod template, so the Pods are replaced once during the upgrade. Review your values if they rely on a known secret:

- `server.command` with `-S /etc/varnish/secret`: use `-S /etc/varnish/shared/secret`.
- `server.extraVolumeMounts`, `server.extraContainers` or `server.extraInitContainers` using the `<release>-config-secret` volume: the volume no longer exists, and the Pod is rejected.
- `varnishadm` run from outside the Pod against an exposed `server.admin.address`: the secret is not known outside the Pod anymore.

Extra containers that need the varnishd CLI mount the `<release>-config-shared` volume at `/etc/varnish/shared` and run `varnishadm -T 127.0.0.1:6082 -S /etc/varnish/shared/secret`. The file has mode 0644, like the Secret volume of 1.11, so a container running as another user can read it, with or without `global.podSecurityContext.fsGroup`.

#### To 1.12.0: the Service is a ClusterIP by default

`server.service.type` defaults to `ClusterIP`, not `NodePort`. A release that did not set it loses its node ports on upgrade, also when it sets `server.service.http.nodePort`, `server.service.https.nodePort` or the `nodePort` of an extra Service: these are ignored unless the type is `NodePort`. Set `server.service.type: NodePort` to keep reaching Varnish through the nodes.

#### To 1.12.0: the default liveness probe runs varnishadm ping

Without a handler, `server.livenessProbe` was a TCP check on the HTTP port. It now runs `varnishadm ping` in the Varnish Cache container, and `server.livenessProbe.failureThreshold` defaults to 7, not 3. A release that sets `httpGet`, `tcpSocket` or `exec` in `server.livenessProbe` keeps its handler, and gets the new `failureThreshold` unless it sets one.

The new check fails while the varnishd CLI does not answer, which includes the time a slow CLI command takes: see `server.livenessProbe` before upgrading a release whose VCL takes more than a minute to load. To keep the previous probe:

```yaml
server:
  livenessProbe:
    tcpSocket: {}
    failureThreshold: 3
```

#### To 1.9.0: user and group changed from 999 to 1000

The chart version jumps from 0.1.x to 1.9.0, as `varnish-cache` and `varnish-enterprise` are now released together, with the same version.

The containers now run as user 1000 with `fsGroup` 1000, the `varnish` user and group of the official image, instead of 999.

Kubernetes changes the group ownership of most volumes to the new `fsGroup` (`emptyDir`, ConfigMaps, Secrets and most block-backed PersistentVolumeClaims), but not of `hostPath` volumes, in-tree `nfs` volumes or CSI volumes whose driver ignores `fsGroup`. If you mount such volumes with `server.extraVolumes` and they hold files written by user 999, either change their ownership before upgrading (`chown -R 1000:1000 <path>`), or keep the previous IDs:

```yaml
global:
  podSecurityContext:
    fsGroup: 999
  securityContext:
    runAsUser: 999
```

The otel sidecar (`server.otel`) does not start with user 999, as it does not exist in the image.

On large PersistentVolumeClaims, setting `global.podSecurityContext.fsGroupChangePolicy: OnRootMismatch` avoids changing the ownership of every file each time a Pod starts.

## Support

Community support for Varnish Helm Chart is provided via [GitHub](https://github.com/varnish/helm-varnish-cache).

Please contact [Varnish Software](https://www.varnish-software.com/contact-us/) for a commercial support.

## Configurations

### Data types

**string**

A string. While the YAML spec does not require strings to be quoted, it is highly recommended to quote strings to prevent YAML type coercion (e.g., values such as `country: NO` are treated as `country: false` by YAML).

Example:

```yaml
key1: "value"

## or multi-line
key2: |
  value
```

**number**

A number.

```yaml
key1: 42

## or float
key2: 3.14
```

**boolean**

A true or false. While the YAML spec also treats keywords such as "yes" and "no" as true and false, respectively, it is highly recommended to use explicit true and false as the value for maintainability.

```yaml
key1: true
```

**object**

A pair of key value.

```yaml
key1:
  subkey1: "string"
  subkey2: 3.14
  subkey3: true

## alternatively, using JSON syntax
key2: { "subkey1": "string", "subkey2": 3.14, "subkey3": true }
```

**array of objects**

An array of objects.

```yaml
key1:
  - name: "value1"
    subkey: "value"
  - name: "value2"
    subkey: "value"
```

**array of strings**

An array of strings.

```yaml
key1:
  - "string1"
  - "string2"
  - "string3"

## alternatively, using JSON syntax
key1: ["string1", "string2", "string3"]
```

**template string**

A pair of key value as a string. Template functions exposed by Helm are available in this type.

```yaml
key1: |
  subkey1: {{ .Release.Name | quote }}
  subkey2: "hello, world"

## in array of objects
key2: |
  - name: {{ .Release.Name | quote }}
    subkey1: "hello, world"
```

### Chart configurations

**nameOverride**

- Type: string
- Default: name of the cart (e.g., `varnish-cache`)

Overrides the name of the chart (without the release name). For example, setting `nameOverride` to "hello" would produce a deployment named "release-name-hello". Containers within a pod derive their name from this setting.

By default, the name of the chart is used (i.e., "varnish-cache")

**fullnameOverride**

- Type: string
- Default: composition of a release name and name of the chart (e.g., "release-name-varnish-cache")

Overrides the full name of the chart (with the release name). This setting allows overriding both the release name and the deployment name altogether. For example, setting `fullnameOverride` to "hello" would produce a deployment named "hello".

### Global configurations

**global.imagePullSecrets**

- Type: array of object

An array of objects that conforms to the Kubernetes [imagePullSecrets][k8s-pod-v1-containers] definition. When set, each item in an array must consist of an object with a key `name` referencing the Kubernetes secret

For example:

```yaml
global:
  imagePullSecrets:
    - name: registry-quay-k7c2f4m2d5
```

**global.podSecurityContext**

- Type: object

An object that conforms to the Kubernetes [securityContext][k8s-pod-v1-pods] definition of a Pod

For example:

```yaml
global:
  podSecurityContext:
    fsGroup: 1000
```

This securityContext will be set on all Pods within this chart. For setting securityContext on all containers, see `global.securityContext`.

**global.securityContext**

- Type: object

An object that conforms to the Kubernetes [securityContext][k8s-pod-v1-containers] definition of a Container

For example:

```yaml
global:
  securityContext:
    runAsUser: 1000
    runAsNonRoot: true
```

This securityContext will be set on all containers within this chart. For setting securityContext on the Pod itself, see `global.podSecurityContext`.

### Service Account configurations

**serviceAccount.create**

- Type: boolean
- Default: `true`

Create a Kubernetes service account to use with the deployment.

**serviceAccount.labels**

- Type: object or template string

Applies extra labels to the service account. The value can be set as either an object or a template string.

**serviceAccount.annotations**

- Type: object or template string

Applies extra annotations to the service account. The value can be set as either an object or a template string.

**serviceAccount.name**

- Type: string

Overrides the name of the service account. By default, the full name of the chart is used.

### Server configurations

**server.replicas**

- Type: number
- Default: `1`

Specifies the number of replicas to deploy Varnish Cache server. The value is ignored if `server.autoscaling.enabled` is set to true, or `server.kind` is "DaemonSet".

**server.kind**

- Type: string
- Default: `Deployment`

Specifies the type of deployment to deploy Varnish Cache server. The value can be one of `Deployment`, `DaemonSet`, or `StatefulSet` depending on usage scenarios (see examples).

**server.serviceName**

- Type: string
- Default: `""`

Sets the name of the governing Service of the StatefulSet (`spec.serviceName`). Only used when `server.kind` is "StatefulSet". The value is used literally: it is not rendered as a template. If empty, the name of the Service created by this chart is used.

When `server.service.enabled` is `false`, the chart creates no such Service, and the default name refers to a Service that does not exist: set this to the name of an existing Service.

Kubernetes only creates per-Pod DNS records (`<pod>.<serviceName>`) when the governing Service is headless. The Service created by this chart is not headless unless `server.service.clusterIP` is "None".

This field is immutable: changing it on an installed release requires deleting the StatefulSet first (`kubectl delete statefulset <name> --cascade=orphan`), then running `helm upgrade`. The Pods adopted by the new StatefulSet keep their old `spec.subdomain`: delete them (one at a time) so they are recreated with DNS records under the new Service.

**server.labels**

- Type: object or template string

Applies extra labels to the deployment. The value can be set as either an object or a template string. Labels specified here will be applied to the deployment itself. To apply labels on the Pod, use `server.podLabels`.

**server.annotations**

- Type: object or template string

Applies extra annotations to the deployment. The value can be set as either an object or a template string. Deployment annotations can be used to for applying additional metadata or for integrating with external tooling. The annotations specified here will be applied to the deployment itself. To apply labels on the Pod, use `server.podAnnotations`.

**server.strategy**

- Type: object or template string

Configures [deployment strategy][k8s-deployment-strategy] to replace existing Pod with a new one. This configuration is only available when `server.kind` is set to Deployment. For StatefulSet and DaemonSet, see `server.updateStrategy`.

**server.updateStrategy**

- Type: object or template string

Configures update strategy for updating Pods when a change is made to the manifest. This configuration is only available when `server.kind` is set to StatefulSet or DaemonSet. For Deployment, see `server.strategy`.

*Note: While both StatefulSet and DaemonSet share the same `updateStrategy` configuration key, its applicable values are different. See [updateStrategy on StatefulSet][k8s-statefulset-updatestrategy] and [updateStrategy on DaemonSet][k8s-daemonset-updatestrategy].*

**server.shareProcessNamespace**

- Type: boolean

Whether to enable shared PID namespace between all containers in a Pod. This is useful for a scenario where it is necessary to send a signal to a process across a container.

**server.workDir**

- Type: string
- Default: `""`

Sets the Varnish working directory (the `-n` argument of varnishd), relative to `/var/lib/varnish`. When set to "-", the Pod name is used. When empty, varnishd runs without `-n` and uses the Varnish default, so `varnishstat`, `varnishadm` and `varnishlog` work without `-n` in `kubectl exec` and in extra containers.

**server.http.enabled**

- Type: boolean
- Default: `true`

Configures Varnish to listen for HTTP traffic.

**server.http.port**

- Type: number
- Default: `6081`

Configures the TCP port on which Varnish will listen for HTTP traffic. This port is used for Varnish to bind to within a container. To change the port exposed via service to other applications, see `server.service.http.port`.

**server.http.address**

- Type: string
- Default: `0.0.0.0`

Configures the address on which Varnish will listen for HTTP traffic. Ignored when `server.http.podIP` is `true`.

**server.http.podIP**

- Type: boolean
- Default: `true`

Configures Varnish to listen for HTTP traffic on the Pod IP address instead of `server.http.address`. Note that this makes port forwarding with kubectl harder.

**server.http.hostPort**

- Type: number

Sets the port to expose HTTP traffic directly on the node the Pod runs on, as the container's [hostPort][k8s-pod-v1-containers].

**server.tls.enabled**

- Type: boolean
- Default: `false`

Configures Varnish to listen for HTTPS traffic using native TLS. When enabled, `server.tls.config` should also be set. Certificates may be mounted into the Pod using `server.extraVolumeMounts` and `server.extraVolumes`.

**server.tls.port**

- Type: number
- Default: `6443`

Configures the TCP port on which Varnish will listen for HTTPS traffic. This port is used for Varnish to bind to within a container. To change the port exposed via service to other applications, see `server.service.https.port`.

**server.tls.hostPort**

- Type: number

Sets the port to expose HTTPS traffic directly on the node the Pod runs on, as the container's [hostPort][k8s-pod-v1-containers].

**server.tls.address**

- Type: string
- Default: `0.0.0.0`

Configures the address on which Varnish will listen for HTTPS traffic. Only applicable when neither `server.tls.config` nor `server.tls.configFile` is set.

**server.tls.config**

- Type: template string

The TLS configuration, passed to varnishd with `-A`. It is recommended to reference the port with the `{{ .Values.server.tls.port }}` template string to keep the configuration in sync with the service.

For example:

```yaml
server:
  tls:
    enabled: true
    config: |
      frontend = {
        host = ""
        port = "{{ .Values.server.tls.port }}"
      }

      pem-file = "/etc/varnish/certs/example.pem"
```

**server.tls.configFile**

- Type: string

Uses the content of the given file as `server.tls.config`. The file is parsed as a template string and must be placed inside the `files/` directory of the Helm chart. Overrides `server.tls.config` if set.

**server.admin.address**

- Type: string
- Default: `127.0.0.1`

Configures the address for Varnish management interface.

**server.admin.port**

- Type: number
- Default: `6082`

Configures the port for Varnish management interface.

**server.extraListens**

- Type: array of objects

An array of extra ports for Varnish to listen to.

For example:

```yaml
extraListens:
  - name: proxy
    address: "0.0.0.0"
    port: 6888
    proto: "PROXY"

  - name: proxy-sock
    path: "/tmp/varnish-proxy.sock"
    user: "www"
    group: "www"
    mode: "0700"
    proto: "PROXY"
```

**server.extraListens[].name**

- Type: string

The name of the listen. This name will be accessible in VCLs via `local.socket`.

**server.extraListens[].proto**

- Type: string

The protocol of the listen. Must be one of `PROXY` or `HTTP`. Default to HTTP if not set.

**server.extraListens[].port**

- Type: number
- Required: yes, unless `server.extraListens[].path` is set

The port to listens to. Only applicable for TCP listens.

**server.extraListens[].address**

- Type: string

The address to listens to. Only applicable for TCP listens.

**server.extraListens[].hostPort**

- Type: number

The port to expose this listen directly on the node the Pod runs on, as the container's [hostPort][k8s-pod-v1-containers]. Only applicable for TCP listens.

**server.extraListens[].path**

- Type: string
- Required: yes, unless `server.extraListens[].port` is set

The path of UNIX domain socket to listens as. Only applicable for UNIX domain socket.

**server.extraListens[].user**

- Type: string

The user owning the UNIX domain socket. Only applicable for UNIX domain socket.

**server.extraListens[].group**

- Type: string

The group owning the UNIX domain socket. Only applicable for UNIX domain socket.

**server.extraListens[].mode**

- Type: string

The file mode octet for the UNIX domain socket. Only applicable for UNIX domain socket.

**server.ttl**

- Type: number
- Default: `120`

Sets the default Time To Live (in seconds) for a cached object.

**server.minThreads**

- Type: number
- Default: `50`

Sets the minimum number of worker threads in each pool. See also [varnishd documentation][varnishd].

**server.maxThreads**

- Type: number
- Default: `1000`

Sets the maximum number of worker threads in each pool. See also [varnishd documentation][varnishd].

**server.threadTimeout**

- Type: number
- Default: `120`

Sets the threshold in seconds where idle threads are destroyed after least this duration.

**server.extraArgs**

- Type: string or array of strings
- Default: `[]`

Sets the extra arguments to the varnishd. A string is split on whitespace into separate arguments, while each item of a list is passed as a single argument, so use a list for values containing spaces.

**server.parameters**

- Type: object

Sets Varnish parameters (the `-p` argument of varnishd). Parameter names are converted from camelCase to snake_case, and arrays are joined with a comma.

For example:

```yaml
server:
  parameters:
    backendIdleTimeout: "60"
    feature:
      - "+http2"
```

will result in `-p backend_idle_timeout=60 -p feature=+http2`.

**server.extraInitContainers**

- Type: array of objects or template string
- Default: `[]`

An array of objects that conform to the Kubernetes [initContainers][k8s-pod-v1-pods] definition of a Pod. This can be used to run initialization tasks before varnishd starts. Note that `initContainers` cannot be changed once it is applied. To update this value after the initial deploy, uninstall Varnish Cache Helm Chart from the cluster and reinstall. The value can be set as either an array of objects or a template string.

**server.extraContainers**

- Type: array of objects or template string
- Default: `[]`

An array of objects that conforms to the Kubernetes [containers][k8s-pod-v1-pods] definition of a Pod. This can be used to add a sidecar container to varnishd. The value can be set as either an array of objects or a template string.

**server.extraVolumeClaimTemplates**

- Type: array of objects or template string

An array of objects that conforms to the Kubernetes [VolumeClaimTemplates][k8s-volume-claim-templates] definition of a StatefulSet workload. This configuration is only available when `server.kind` is set to StatefulSet.

**server.extraVolumeMounts**

- Type: array of objects or template string

An array of objects that conforms to the Kubernetes [volumeMounts][k8s-pod-v1-containers] definition of a Container. This configuration is used to mount extra volumes defined in `server.extraVolumes` into the Varnish Cache container. The value can be set as either an array of objects or a template string.

**server.extraVolumes**

- Type: array of objects or template string

An array of objects that conforms to the Kubernetes [volumes][k8s-pod-v1-pods] definition of a Pod. This configuration is used to define volumes to be used in `server.extraVolumeMounts`, or within `server.extraContainers`, or within `server.extraInitContainers`. The value can be set as either an array of objects or a template string.

**server.vclConfig**

- Type: template string
- Required: yes

A VCL configuration for Varnish Cache.

For example:

```yaml
server:
  vclConfig: |
    vcl 4.1;

    backend default {
      .host = "www.example.com";
      .port = "80";
    }

    sub vcl_backend_fetch {
      set bereq.http.Host = "www.example.com";
    }
```

**server.vclConfigs**

- Type: object of template strings

Extra VCL configuration where a filename as a key and template string as a value. The path to store `server.vclConfigs` will be relative to that of `server.vclConfigPath`. For example, given the following configuration:

```yaml
server:
  vclConfigPath: "/etc/varnish/default.vcl"

  vclConfigs:
    extra.vcl: |
      vcl 4.1;

      backend default {
        .host = "127.0.0.1";
        .port = "8090";
      }
```

The file will be saved as `/etc/varnish/extra.vcl`.

If the filename in `server.vclConfigs` matches the name in `server.vclConfigPath`, it will be treated in the same way as `server.vclConfig`. In this case, `server.vclConfig` must not be set. For example:

```yaml
server:
  vclConfigPath: "/etc/varnish/default.vcl"

  # This is effectively the same as setting server.vclConfig: "..."
  vclConfigs:
    default.vcl: |
      vcl 4.1;

      backend default {
        .host = "127.0.0.1";
        .port = "8090";
      }

  # In this case, vclConfig must be unset.
  vclConfig: ""
```

**server.vcls.routes**

- Type: array of objects

Per-domain VCL routing. When set, the chart generates a routing VCL and a cmdfile that load each route as a separate VCL and select it based on the Host header, superseding `server.vclConfig`, `server.vclConfigFile`, `server.vclConfigs` and `server.cmdfileConfig` (which must not be set). Each route must set `vclContent`, and can set `name` (defaults to the first hostname, prefixed with `route_` if it does not start with a letter) and `hostnames`. As it is used as a VCL label, `name` must start with a letter. A route without hostnames is a catch-all and must be the last one.

For example:

```yaml
server:
  vcls:
    routes:
      - name: foo-site
        hostnames:
          - foo.com
          - www.foo.com
        vclContent: |
          vcl 4.1;
          backend default { .host = "foo-backend"; }
      - vclContent: |
          vcl 4.1;
          backend default none;
          sub vcl_recv { return (synth(404)); }
```

**server.vcls.includes**

- Type: object of template string

Shared VCL files placed in `/etc/varnish/vcls/`, next to the route VCLs. Each key is a filename and each value a template string. Requires `server.vcls.routes`. Route VCLs include them with a relative path, as plain filenames are looked up in `vcl_path` instead.

For example:

```yaml
server:
  vcls:
    includes:
      helpers.vcl: |
        sub common_recv { }
    routes:
      - hostnames:
          - foo.com
        vclContent: |
          vcl 4.1;
          include "./helpers.vcl";
          backend default none;
          sub vcl_recv { call common_recv; }
```

**server.vclConfigPath**

- Type: string
- Default: `/etc/varnish/default.vcl`

A path to the main VCL configuration. This configuration affects the location where `server.vclConfig` will be saved to, as well as the `VARNISH_VCL_CONF` environment variable in the Varnish Cache container.

**server.cmdfileConfig**

- Type: template string

A [CLI command file][varnish-cmdfile] for running management commands when `varnishd` is launched. For example, when loading extra VCL in multi-tenancy mode.

For example:

```yaml
server:
  cmdfileConfig: |
    vcl.load vcl_tenant1 /etc/varnish/tenant1.vcl
    vcl.label label_tenant1 vcl_tenant1
    vcl.load vcl_main /etc/varnish/main.vcl
    vcl.use vcl_main
```

**server.cmdfileConfigPath**

- Type: string
- Default: `/etc/varnish/cmds.cli`

A path to the [CLI command file][varnish-cmdfile]. This configuration affects the location where `server.cmdfileConfig` will be saved to, as well as the `-I` argument in the Varnish Cache container when `server.cmdfileConfig` is not empty.

**server.image.repository**

- Type: string
- Default: `quay.io/varnish-software/varnish-plus`

Sets the repository for Varnish Cache image.

**server.image.pullPolicy**

- Type: string
- Default: `IfNotPresent`

Sets the [imagePullPolicy][k8s-pod-v1-containers] for the Varnish Cache image. This can be one of Always, Never, or IfNotPreset.

**server.image.tag**

- Type: string
- Default: _same as appVersion_

Sets the tag for the Varnish Cache image. By default, this is set to the same application version as in the Varnish Cache Helm Chart. If the tag is set to non-exact versions (such as "latest", or "6.0"), make sure to set `server.image.pullPolicy` to "Always" to make sure the image is always updated.

**server.podAnnotations**

- Type: object or template string

Applies extra annotations to the Pod. The value can be set as either an object or a template string. Pod annotations can be used to for applying additional metadata or for integrating with external tooling. Annotations specified here will be applied to the Pod. To apply labels on the deployment, use `server.annotations`.

**server.podLabels**

- Type: object or template string

Applies extra labels to the Pod. The value can be set as either an object or a template string. Labels specified here will be applied to the Pod itself. To apply labels on the deployment, use `server.labels`.

**server.securityContext**

- Type: object

An object that conforms to the Kubernetes [securityContext][k8s-pod-v1-containers] definition of a Container

For example:

```yaml
server:
  securityContext:
    runAsUser: 1000
```

This securityContext will be set on the Varnish Cache container. For setting securityContext on the Pod itself, see `global.podSecurityContext`. For setting securityContext to all containers, see `global.securityContext`.

**server.startupProbe**

- Type: object

An object that conforms to the Kubernetes [startupProbe][k8s-pod-v1-containers] definition of a Container.

For example:

```yaml
server:
  startupProbe:
    initialDelaySeconds: 5
    periodSeconds: 10
    timeoutSeconds: 1
    successThreshold: 1
    failureThreshold: 3
```

**server.startupProbe.httpGet**

- Type: object

Uses Kubernetes [httpGet probe][k8s-probes] instead of TCP probe. Port will be automatically injected. It is possible to provide extra configuration options that conforms to the Kubernetes httpGet probe definition.

For example, to enable httpGet probe mode:

```yaml
server:
  startupProbe:
    httpGet:
```

To specify path and add extra headers:

```yaml
server:
  startupProbe:
    httpGet:
      path: "/healthz"
      httpHeaders:
        - name: X-Health-Check
          value: k8s
```

Varnish Helm Chart doesn't provide a default health check endpoint, so it is necessary to configure Varnish to return 200 OK for this endpoint via a VCL. For example:

```yaml
server:
  vclConfig: |
    vcl 4.1

    backend default {
      .host = "www.example.com";
      .port = "80";
    }

    sub vcl_recv {
      if (req.url ~ "^/healthz(/.*)?$") {
        # or pass to backend, etc.
        return synth(200, "OK");
      }
    }
```

**server.readinessProbe**

- Type: object

An object that conforms to the Kubernetes [readinessProbe][k8s-pod-v1-containers] definition of a Container.

Without a handler, the probe is a TCP check on `server.http.port`: it tells that varnishd accepts connections, not that it serves requests. To detect a Varnish that accepts but does not serve, use `httpGet` against a route answered by the VCL:

```yaml
server:
  readinessProbe:
    httpGet:
      path: /healthz
  vclConfig: |
    vcl 4.1;

    backend default {
      .host = "www.example.com";
      .port = "80";
    }

    sub vcl_recv {
      if (req.url == "/healthz") {
        return (synth(200, "OK"));
      }
    }
```

**server.readinessProbe.httpGet**

- Type: object

Uses Kubernetes [httpGet probe][k8s-probes] instead of TCP probe. Port will be automatically injected. It is possible to provide extra configuration options that conforms to the Kubernetes httpGet probe definition.

**server.readinessProbe.initialDelaySeconds**

- Type: number
- Default: `5`

Sets the initial delay before the first probe is sent to determine if the Varnish Cache Pod is ready to accept an incoming connection.

**server.readinessProbe.periodSeconds**

- Type: number
- Default: `10`

Sets the delay between each probe to determine if the Varnish Cache Pod is ready to accept an incoming connection after the initial probe.

**server.readinessProbe.timeoutSeconds**

- Type: number
- Default: `1`

Sets the timeout for the probe to wait for a response from the Varnish Cache Pod.

**server.readinessProbe.successThreshold**

- Type: number
- Default: `1`

Sets the number of times when a consecutive successful response is considered a success and the Varnish Cache Pod is considered ready to accept an incoming connection.

**server.readinessProbe.failureThreshold**

- Type: number
- Default: `3`

Sets the number of times when a consecutive failure response is considered a failure and the Varnish Cache Pod is considered unhealthy.

**server.livenessProbe**

- Type: object

An object that conforms to the Kubernetes [livenessProbe][k8s-pod-v1-containers] definition of a Container.

Without a handler, the probe runs `varnishadm ping` in the Varnish Cache container, with the `-n` given by `server.workDir`. It needs no listener, and fails when the varnishd manager process does not answer on its CLI within `timeoutSeconds`. That is the case when the manager hangs, and when the cache process is stuck and no longer answers the manager. A cache process that is stopped (`varnishadm stop`) does not fail it: `server.readinessProbe` then takes the Pod out of the Service. Any handler set here replaces this default.

The ping does not tell that Varnish serves requests. A Varnish that accepts connections but answers none of them, for instance because all its worker threads are busy, still answers the ping, and still passes the TCP check of the default `server.readinessProbe`: no default probe detects it. Set the `httpGet` readiness probe shown in `server.readinessProbe` to take such a Pod out of the Service.

The manager runs one CLI command at a time, so the probe also fails for as long as another command runs, while Varnish serves requests: a `vcl.load` with a long compilation, for instance under a low CPU limit, or with a slow `vcl_init`. This is why `failureThreshold` defaults to 7: with `periodSeconds: 10`, the container is restarted after a bit more than a minute without an answer, which is longer than the manager waits for the cache process (`cli_timeout`, 60 seconds by default). Raise `failureThreshold` when `cli_timeout` is raised or when a CLI command can take longer than that.

Set `tcpSocket: {}` to get the TCP check that charts before 1.12.0 used, which does not depend on the CLI:

```yaml
server:
  livenessProbe:
    tcpSocket: {}
```

Do so when the image has no `varnishadm` or no `/bin/sh`. That TCP check is also the default when `server.command` is set or when `server.extraArgs` holds a `-n`, as the chart then does not know the working directory of varnishd, when `server.extraArgs` holds `-T none`, as varnishd then has no CLI listener, and when `tcpSocket` is set without a value.

An `httpGet` check against a route that needs a backend is not advised here: a backend outage would restart the Pods.

**server.livenessProbe.httpGet**

- Type: object

Uses Kubernetes [httpGet probe][k8s-probes] instead of TCP probe. Port will be automatically injected. It is possible to provide extra configuration options that conforms to the Kubernetes httpGet probe definition.

See also `server.startupProbe.httpGet`.

**server.livenessProbe.initialDelaySeconds**

- Type: number
- Default: `30`

Sets the initial delay before the first probe is sent to determine if the Varnish Cache Pod is still ready to accept an incoming connection (i.e., live).

**server.livenessProbe.periodSeconds**

- Type: number
- Default: `10`

Sets the delay between each probe to determine if the Varnish Cache Pod is still ready to accept an incoming connection after the initial probe.

**server.livenessProbe.timeoutSeconds**

- Type: number
- Default: `5`

Sets the timeout for the probe to wait for a response from the Varnish Cache Pod.

**server.livenessProbe.successThreshold**

- Type: number
- Default: `1`

Sets the number of times when a consecutive successful response is considered a success and the Varnish Cache Pod is considered still ready to accept an incoming connection.

**server.livenessProbe.failureThreshold**

- Type: number
- Default: `7`

Sets the number of times when a consecutive failure response is considered a failure and the Varnish Cache Pod is considered unhealthy (i.e., down). The default leaves the varnishd CLI more than a minute to answer the default probe, see `server.livenessProbe`.

**server.resources**

- Type: object

An object that conforms to the Kubernetes [resources][k8s-pod-v1-containers] definition of a Container. This configuration can be used to limit resources consumed by the Varnish Cache container.

**server.nodeSelector**

- Type: object or template string

An object that conforms to the Kubernetes [nodeSelector][k8s-pod-v1-pods] definition of a Pod. This configuration is used to select a node to schedule a Pod to. The value can be set as either an object or a template string.

**server.tolerations**

- Type: array of strings or template string

An object that conforms to the Kubernetes [tolerations][k8s-pod-v1-pods] definition of a Pod. This configuration is used to allow the Pod to be scheduled to nodes with specific taints. The value can be set as either an array of strings or a template string.

**server.affinity**

- Type: object or template string
- Default (template string):
    ```string
    podAntiAffinity:
      preferredDuringSchedulingIgnoredDuringExecution:
        - weight: 100
          podAffinityTerm:
            labelSelector:
              matchLabels:
                app.kubernetes.io/name: {{ include "varnish-common.name" . }}
                app.kubernetes.io/instance: {{ .Release.Name }}
            topologyKey: kubernetes.io/hostname
    ```

This configuration is used to fine-grain control the scheduling of the Pod. By default, the scheduler prefers to run each Varnish Cache Pod on a different node, and puts two Pods on the same node when it has no other choice. To disable this behavior, set to empty string (""). The value can be set as either an object or a template string.

To require one Pod per node:

```yaml
server:
  affinity: |
    podAntiAffinity:
      requiredDuringSchedulingIgnoredDuringExecution:
        - labelSelector:
            matchLabels:
              app.kubernetes.io/name: {{ include "varnish-common.name" . }}
              app.kubernetes.io/instance: {{ .Release.Name }}
          topologyKey: kubernetes.io/hostname
```

A Pod that cannot get a node of its own then stays Pending. This includes the surge Pod of a Deployment rolling update when there are as many replicas as nodes: with fewer than four replicas the default strategy removes no old Pod first, so the rollout stalls unless `server.strategy` sets `rollingUpdate.maxUnavailable` to 1 or more, or a spare node exists.

Charts before 1.12.0 required one Pod per node by default. The Pods of a release made with one of them keep that rule until they are replaced, and the scheduler applies it to the Pods that would join them on their node. The first upgrade of such a release is therefore still a rollout under the constraint above: the preferred default takes effect from the rollout after it.

**server.topologySpreadConstraints**

- Type: array or template string

A list that conforms to the Kubernetes [topologySpreadConstraints](https://kubernetes.io/docs/concepts/scheduling-eviction/topology-spread-constraints/) definition of a Pod. This configuration is used to spread Pods evenly across zones, nodes or other topology domains. A constraint without a `labelSelector` (or with `labelSelector: null`) selects the Pods of this release. The value can be set as either an array or a template string.

For example, to spread Pods evenly across availability zones:

```yaml
server:
  topologySpreadConstraints:
    - maxSkew: 1
      topologyKey: topology.kubernetes.io/zone
      whenUnsatisfiable: DoNotSchedule
      matchLabelKeys:
        - pod-template-hash
```

`matchLabelKeys: [pod-template-hash]` (Kubernetes 1.27+) is recommended with `server.kind=Deployment`. Without it, the Pods of the old and the new ReplicaSet are counted together during a rolling update, and the new Pods can end up unevenly spread once the old ones are gone.

**server.delayedShutdown.method**

- Type: string, one of `none`, `sleep`, or `mempool`
- Availability: v1.1.0

Sets the method for Kubernetes to delay sending a SIGHUP to Varnish Cache. This is useful for rolling updates or when scaling down, where the load balancer component may still attempt to forward requests to Varnish Cache instance when Varnish Cache has already received a SIGHUP, leading to HTTP 502 errors.

Multiple methods are provided here:

- `sleep` will simply sleep in the `preStop` for `server.delayedShutdown.sleep.seconds` seconds. This is the simplest way to delay the shutdown of Varnish Cache when the time taken for the load balancer component to stop forwarding traffic to Varnish Cache is largely fixed.
- `mempool` polls varnishstat for `MEMPOOL.sess` to go down to zero. This allows for the quickest shutdown but requires tuning `server.delayedShutdown.mempool.pollSeconds` to traffic patterns (as `MEMPOOL.sess` may become 0 momentary).

When `server.terminationGracePeriodSeconds` is left at 0, it is derived from the method: the configured delay plus 60 seconds for `sleep`. The `mempool` method has no fixed duration, so `server.terminationGracePeriodSeconds` **must** be set with it, to the longest time a drain is allowed to take.

**server.delayedShutdown.sleep.seconds**

- Type: number
- Default: `90`
- Availability: v1.1.0

Sets the number of seconds to sleep before SIGHUP is sent to Varnish Cache. Only applicable when `server.delayedShutdown.method` is set to "sleep".

**server.delayedShutdown.mempool.pollSeconds**

- Type: number
- Default: `1`
- Availability: v1.1.0

Sets the number of seconds to poll for `MEMPOOL.sess` stats. Only applicable when `server.delayedShutdown.method` is set to "mempool".

This value requires tuning to traffic patterns. If the time between each traffic took more than `server.delayedShutdown.mempool.pollSeconds`, then Varnish Cache could be signaled to SIGHUP too early, leading to an HTTP 502 error on the load balancer (as Varnish Cache already stopped accepting connection).

**server.delayedShutdown.mempool.waitSeconds**

- Type: number
- Default: `5`
- Availability: v1.1.0

Sets the number of seconds to wait after `MEMPOOL.sess` turned zero. Only applicable when `server.delayedShutdown.method` is set to "mempool".

**server.terminationGracePeriodSeconds**

- Type: number

Sets the termination grace period seconds for Varnish Cache to shut down until Kubernetes sends the process a SIGKILL. When `server.delayedShutdown` is used, this value should be set to the **maximum** time it took for Varnish Cache to fully shutdown.

The value to set here depends on the cluster setup. For example, an AWS Load Balancer may still forward requests to Varnish for `deregistration_delay.timeout_seconds` which is set to 300 seconds by default. If `server.delayedShutdown` took 30 seconds, then `server.terminationGracePeriodSeconds` should be set to _at least_ 330 seconds in order to have a zero-downtime during a rolling update or scaling down.

When set to 0 (the default), the value is derived from `server.delayedShutdown` (see `server.delayedShutdown.method`), or left to the Kubernetes default of 30 seconds when no delayed shutdown is configured.

**server.autoscaling**

- Type: object

An object for configuring [HorizontalPodAutoscaling][k8s-hpa].

**server.autoscaling.enabled**

- Type: boolean
- Default: `false`

Enables the [HorizontalPodAutoscaling][k8s-hpa] with the Varnish Cache Pod. `server.replicas` is ignored if autoscaling is enabled. Rendering fails when `server.kind` is `DaemonSet`, which has no replicas to scale.

**server.autoscaling.minReplicas**

- Type: number
- Default: `1`

Sets the minimum number of replicas to always keep running.

**server.autoscaling.maxReplicas**

- Type: number
- Default: `100`

Sets the maximum number of replicas to run at most.

**server.autoscaling.behavior**

- Type: object or template string
- Availability: v1.1.0

Sets the [HorizontalPodAutoscaling][k8s-hpa] behavior. The value can be set as either an object or a template string.

**server.autoscaling.metrics**

- Type: object or template string

Sets the [HorizontalPodAutoscaling][k8s-hpa] metrics. The value can be set as either an object or a template string.

**server.pdb**

- Type: object

An object for configuring [PodDisruptionBudget][k8s-pdb].

**server.pdb.enabled**

- Type: boolean
- Default: `false`

Enables PodDisruptionBudget.

**server.pdb.minAvailable**

- Type: string or number
- Required: yes, if `server.pdb.enabled` is true and `server.pdb.maxUnavailable` is not set

Sets the number or percentage of pods that must be available after the eviction.

**server.pdb.maxUnavailable**

- Type: string or number
- Required: yes, if `server.pdb.enabled` is true and `server.pdb.minAvailable` is not set

Sets the number or percentage of pods that can be unavailable after the eviction.

**server.varnishncsa**

- Type: object

An object for configuring [varnishncsa][varnishncsa].

**server.varnishncsa.enabled**

- Type: boolean
- Default: `true`

Enables HTTP request logging via [varnishncsa][varnishncsa].

**server.varnishncsa.image.repository**

- Type: string
- Default: `-`

Sets the repository for Varnish Cache image for use with varnishncsa. The Varnish image used here must be the same version as the Varnish Cache server. Set this to "-" to inherit the value of `server.image.repository`.

**server.varnishncsa.image.pullPolicy**

- Type: string
- Default: `-`

Sets the [imagePullPolicy][k8s-pod-v1-containers] for the Varnish Cache image for use with varnishncsa. This can be one of Always, Never, or IfNotPreset. Set this to "-" to inherit the value of `server.image.pullPolicy`.

**server.varnishncsa.image.tag**

- Type: string
- Default: `-`

Sets the tag for the Varnish Cache image for use with varnishncsa. The Varnish image used here must be the same version as the Varnish Cache server. Set this to "-" to inherit the value of `server.image.tag`.

**server.varnishncsa.securityContext**

- Type: object

An object that conforms to the Kubernetes [securityContext][k8s-pod-v1-containers] definition of a Container.

For example:

```yaml
server:
  securityContext:
    runAsUser: 1000
```

This securityContext will be set on the varnishncsa container. For setting securityContext on the Pod itself, see `global.podSecurityContext`. For setting securityContext to all containers, see `global.securityContext`.

**server.varnishncsa.extraArgs**

- Type: array of strings

Sets the extra arguments to varnishncsa.

**server.varnishncsa.extraEnvs**

- Type: object, array of objects, or template string

Sets additional environment variables for the varnishncsa container. Can be set as an object, an array of objects, or a template string.

**server.varnishncsa.resources**

- Type: object

An object that conforms to the Kubernetes [resources][k8s-pod-v1-containers] definition of a Container. This configuration can be used to limit resources consumed by the varnishncsa container.

**server.varnishncsa.extraVolumeMounts**

- Type: array of objects or template string

An array of objects that conforms to the Kubernetes [volumeMounts][k8s-pod-v1-containers] definition of a Container. This configuration is used to mount extra volumes defined in `server.extraVolumes` into the varnishncsa container. The value can be set as either an array of objects or a template string.

**server.otel.enabled**

- Type: boolean
- Default: `false`

Runs `/usr/bin/varnish-otel` in a sidecar container to export Varnish logs and metrics to an OTLP (OpenTelemetry Protocol) endpoint. `varnish-otel` is included in the official `varnish` image since 9.0.3.

**server.otel.image.repository**

- Type: string
- Default: `-`

Sets the image repository of the OTEL sidecar. The image must be the same Varnish version as the server. When set to "-", `server.image.repository` is used.

**server.otel.image.pullPolicy**

- Type: string
- Default: `-`

Sets the [imagePullPolicy][k8s-pod-v1-containers] of the OTEL sidecar. When set to "-", `server.image.pullPolicy` is used.

**server.otel.image.tag**

- Type: string
- Default: `-`

Sets the image tag of the OTEL sidecar. When set to "-", `server.image.tag` is used.

**server.otel.securityContext**

- Type: object

An object that conforms to the Kubernetes [securityContext][k8s-pod-v1-containers] definition of a Container. This securityContext will be set on the OTEL container.

**server.otel.resources**

- Type: object

An object that conforms to the Kubernetes [resources][k8s-pod-v1-containers] definition of a Container. This configuration can be used to limit resources consumed by the OTEL container.

**server.otel.env**

- Type: object, array of objects, or template string

Sets environment variables of the OTEL container, typically to configure the OpenTelemetry exporters. See also the [OpenTelemetry environment variables specification](https://opentelemetry.io/docs/specs/otel/configuration/sdk-environment-variables/).

For example:

```yaml
server:
  otel:
    enabled: true
    env:
      OTEL_EXPORTER_OTLP_ENDPOINT: "http://otel-collector:4318"
```

**server.service**

- Type: object

An object for configuring [Service][k8s-service].

**server.service.enabled**

- Type: boolean
- Default: `true`

Enables the [Service][k8s-service] for Varnish Enterprise.

**server.service.labels**

- Type: object or template string

Applies extra labels to the Service. The value can be set as either an object or a template string.

**server.service.annotations**

- Type: object or template string

Applies extra annotations to the Service. The value can be set as either an object or a template string.

**server.service.type**

- Type: string
- Default: `ClusterIP`

Sets the type of the Service. Can be either `ClusterIP`, `LoadBalancer`, or `NodePort`.

**server.service.internalTrafficPolicy**

- Type: string
- Default: `Cluster`

Sets the internal traffic policy for this service. InternalTrafficPolicy describes how nodes distribute service
 traffic they receive on the ClusterIP. Can be set to `Local` or `Cluster`

**server.service.externalTrafficPolicy**

- Type: string
- Default: `Cluster`

Sets the external traffic policy for this service. externalTrafficPolicy describes how nodes distribute service
 traffic they receive on one of the Service's "externally-facing" addresses (NodePorts, ExternalIPs, and
 LoadBalancer IPs). Can be set to `Local` or `Cluster`. Only rendered when `server.service.type` is `NodePort` or
 `LoadBalancer`.

**server.service.clusterIP**

- Type: string

Sets a custom [Service ClusterIP][k8s-service-clusterip]. This value can be set as either an IP address, or a literal string "None". Only applicable when `server.service.type` is set to ClusterIP. When set to "None", Kubernetes will create a Headless Service, skipping the Kubernetes proxying mechanism.

**server.service.loadBalancerIP**

- Type: string

Sets a pre-allocated IP address for use in LoadBalancer.

**server.service.http.enabled**

- Type: boolean
- Default: `true`

Enables HTTP service.

**server.service.http.port**

- Type: number
- Default: `80`

Sets the port to expose HTTP service.

**server.service.http.nodePort**

- Type: number

Sets the port to expose HTTP service directly on the node itself. Only applicable when `server.service.type` is set to NodePort. This value must be within the Kubernetes service-node-port-range (default: 30000-32767).

**server.service.https.enabled**

- Type: boolean
- Default: `false`

Enables HTTPS service. Requires `server.tls.enabled`.

**server.service.https.port**

- Type: number
- Default: `443`

Sets the port to expose HTTPS service.

**server.service.https.nodePort**

- Type: number

Sets the port to expose HTTPS service directly on the node itself. Only applicable when `server.service.type` is set to NodePort. This value must be within the Kubernetes service-node-port-range (default: 30000-32767).

**server.service.extraServices**

- Type: array of object

An array of extra services to expose to as a Service.

For example:

```yaml
extraServices:
  - name: "varnish-proxy"
    targetPort: 6888
    port: 88
```

**server.service.extraServices[].name**

- Type: string
- Required: yes

Sets the name of the Service.

**server.service.extraServices[].targetPort**

- Type: number
- Required: yes

Sets the target ports that are exposed via `server.extraListens`.

**server.service.extraServices[].port**

- Type: number

Sets the port to expose this extra service.

**server.service.extraServices[].nodePort**

- Type: number

Sets the port to expose this extra service on the node itself. Only applicable when `server.service.type` is set to NodePort. This value must be within the Kubernetes service-node-port-range (default: 30000-32767).

**server.ingress**

- Type: object

An object for configuring [Ingress][k8s-ingress].

**server.ingress.enabled**

- Type: boolean
- Default: `false`

Enables the [Ingress][k8s-ingress] for Varnish Enterprise.

**server.ingress.labels**

- Type: object or template string

Applies extra labels to the Ingress. The value can be set as either an object or a template string.

**server.ingress.annotations**

- Type: object or template string

Applies extra annotations to the Ingress. The value can be set as either an object or a template string.

**server.ingress.ingressClassName**

- Type: string

Sets the [Ingress Class][k8s-ingress-class] for selecting Ingress controller to use.

**server.ingress.pathType**

- Type: string
- Default: `Prefix`

Sets the [Ingress Path Type][k8s-ingress-path-type] for the Varnish Enterprise endpoint. The value can be either `Prefix`, `Exact`, or `ImplementationSpecific`. The value to use here depends on the Ingress controller.

**server.ingress.hosts**

- Type: array of object

Sets the hostname for the Ingress. This hostname is used for routing traffic.

**server.ingress.tls**

- Type: array of objects

An array of objects that conforms to [Ingress TLS][k8s-ingress-tls].

### extraManifests

- Type: array of object

An array of objects to attach Kubernetes manifests to the deployment.

For example:

```yaml
extraManifests:
  - name: clusterrole
    data: |
      apiVersion: rbac.authorization.k8s.io/v1
      kind: ClusterRole
      metadata:
        name: {{ .Release.Name }}-clusterrole
      # ...
```

**extraManifests[].name**

- Type: string

The name of the manifest. Only used if extraManifests[].checksum is `true`.

**extraManifests[].checksum**

- Type: boolean

Whether to attach the manifest's checksum to that of the workload in order to force an automatic rollout when the manifest is updated.

**extraManifests[].data**

- Type: object or template string

The full content of the manifest.

[k8s-daemonset-updatestrategy]: https://kubernetes.io/docs/tasks/manage-daemon/update-daemon-set/
[k8s-deployment-strategy]: https://kubernetes.io/docs/concepts/workloads/controllers/deployment/#strategy
[k8s-hpa]: https://kubernetes.io/docs/tasks/run-application/horizontal-pod-autoscale/
[k8s-ingress-class]: https://kubernetes.io/docs/concepts/services-networking/ingress/#ingress-class
[k8s-ingress-path-type]: https://kubernetes.io/docs/concepts/services-networking/ingress/#path-types
[k8s-ingress-tls]: https://kubernetes.io/docs/concepts/services-networking/ingress/#tls
[k8s-ingress]: https://kubernetes.io/docs/concepts/services-networking/ingress/
[k8s-pdb]: https://kubernetes.io/docs/concepts/workloads/pods/disruptions/
[k8s-pod-v1-containers]: https://kubernetes.io/docs/reference/kubernetes-api/workload-resources/pod-v1/#containers
[k8s-pod-v1-pods]: https://kubernetes.io/docs/reference/kubernetes-api/workload-resources/pod-v1/#PodSpec
[k8s-probes]: https://kubernetes.io/docs/tasks/configure-pod-container/configure-liveness-readiness-startup-probes/
[k8s-service-clusterip]: https://kubernetes.io/docs/concepts/services-networking/service/#type-clusterip
[k8s-service]: https://kubernetes.io/docs/concepts/services-networking/service/
[k8s-statefulset-updatestrategy]: https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/#update-strategies
[k8s-volume-claim-templates]: https://kubernetes.io/docs/concepts/workloads/controllers/statefulset/#volume-claim-templates
[varnish-cmdfile]: https://varnish-cache.org/docs/trunk/reference/varnishd.html#cli-command-file
[varnishd]: https://varnish-cache.org/docs/6.0/reference/varnishd.html
[varnishncsa]: https://varnish-cache.org/docs/6.0/reference/varnishncsa.html
