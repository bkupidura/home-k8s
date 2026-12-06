{
  local v1 = $.k.core.v1,
  local p = v1.persistentVolumeClaim,
  local s = v1.service,
  local c = v1.container,
  local d = $.k.apps.v1.deployment,
  cilium+: {
    policy+: {
      traefik+: {
        egress+:: [
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-alert', 'io.kubernetes.pod.namespace': 'monitoring' } }], toPorts: [{ ports: [{ port: '8880', protocol: 'TCP' }] }] },
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } }], toPorts: [{ ports: [{ port: '8428', protocol: 'TCP' }] }] },
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'alertmanager', 'io.kubernetes.pod.namespace': 'monitoring' } }], toPorts: [{ ports: [{ port: '9093', protocol: 'TCP' }] }] },
        ],
      },
      'victoria-metrics-single'+: {
        egress+:: [
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } }], toPorts: [{ ports: [{ port: '8428', protocol: 'TCP' }] }] },
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-alert', 'io.kubernetes.pod.namespace': 'monitoring' } }], toPorts: [{ ports: [{ port: '8880', protocol: 'TCP' }] }] },
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'alertmanager', 'io.kubernetes.pod.namespace': 'monitoring' } }], toPorts: [{ ports: [{ port: '9093', protocol: 'TCP' }] }] },
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'dmh-victoria-metrics', 'io.kubernetes.pod.namespace': 'monitoring' } }], toPorts: [{ ports: [{ port: '8080', protocol: 'TCP' }] }] },
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'kube-state-metrics', 'io.kubernetes.pod.namespace': 'monitoring' } }], toPorts: [{ ports: [{ port: '8080', protocol: 'TCP' }, { port: '8081', protocol: 'TCP' }] }] },
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'prometheus-blackbox-exporter', 'io.kubernetes.pod.namespace': 'monitoring' } }], toPorts: [{ ports: [{ port: '9115', protocol: 'TCP' }] }] },
          { toEntities: ['host', 'remote-node'], toPorts: [{ ports: [{ port: '9100', protocol: 'TCP' }] }] },
        ],
      },
    },
  },
  logging+: {
    parsers+:: {
      'victoria-json': |||
        [PARSER]
            name victoria-json
            format json
            time_key ts
            time_format %Y-%m-%dT%H:%M:%S.%LZ
            time_keep On
      |||,
    },
  },
  monitoring+: {
    extra_scrape+:: {
      [std.format('blackbox_icmp_%s', group_name)]: {
        job_name: std.format('blackbox-icmp-%s', group_name),
        relabel_configs: [
          { source_labels: ['__address__'], target_label: '__param_target' },
          { source_labels: ['__param_target'], target_label: 'instance' },
          { target_label: '__address__', replacement: 'prometheus-blackbox-exporter.monitoring:9115' },
        ],
        metrics_path: '/probe',
        params: {
          module: ['icmp'],
        },
        scrape_interval: '10s',
        static_configs: std.extVar('secrets').monitoring.blackbox_ping[group_name],
      }
      for group_name in std.objectFields(std.extVar('secrets').monitoring.blackbox_ping)
    },
    rules+:: [
      {
        name: 'victoria-metrics',
        rules: [
          {
            alert: 'InstanceDown',
            expr: 'up == 0',
            'for': '5m',
            labels: { service: 'victoria-metrics', severity: 'warning' },
            annotations: {
              summary: 'Prometheus instance {{ $labels.instance }} is down for job {{ $labels.job }}',
            },
          },
          {
            alert: 'BlackboxExporterProbeFailure',
            expr: '1 - avg_over_time(probe_success[10m]) > 0.25',
            'for': '10m',
            labels: { service: 'blackbox-exporter', severity: 'warning' },
            annotations: {
              summary: 'Blackbox-exporter {{ $labels.name }} is failing for job {{ $labels.job }}',
            },
          },
          {
            alert: 'VMReadOnlyStorage',
            expr: 'vm_storage_is_read_only != 0 ',
            labels: { service: 'victoria-metrics', severity: 'critical' },
            annotations: {
              summary: 'Victoria-metrics {{ $labels.instance }} is not able to write new scrapes',
            },
          },
          {
            alert: 'Watchdog',
            expr: 'scalar(1)',
            labels: { service: 'dmh-watchdog', severity: 'info' },
          },
          {
            alert: 'DMHVMActionDefined',
            expr: 'dmh_actions{name="dmh-victoria-metrics", processed="0"} <= 0',
            labels: { service: 'dmh', severity: 'critical' },
            annotations: {
              summary: 'There is no defined actions for dead-man-hand for Victoria Metrics',
            },
          },
          {
            alert: 'AlertmanagerNotificationFailure',
            expr: 'delta(alertmanager_notifications_failed_total[1h]) != 0',
            labels: { service: 'alertmanager', severity: 'critical' },
            annotations: {
              summary: 'Alertmanager unable to send notification for {{ $labels.integration }} integration',
            },
          },
        ],
      },
    ],
  },
  authelia+: {
    access_control+:: [
      {
        order: 1,
        rule: {
          domain: [
            std.format('vm-alert.%s', std.extVar('secrets').domain),
            std.format('vm-server.%s', std.extVar('secrets').domain),
            std.format('alertmanager.%s', std.extVar('secrets').domain),
          ],
          subject: 'group:admin',
          policy: 'one_factor',
        },
      },
    ],
  },
  falco+: {
    exception+:: {
      victoria_metrics: {
        'victoria-metrics-trusted-k8s-api-exception.yaml': std.manifestYamlDoc([
          {
            macro: 'k8s_containers',
            condition: std.format('or container.image.repository in (registry.%s/victoria-metrics)', std.extVar('secrets').domain),
            override: {
              condition: 'append',
            },
          },
        ]),
        'kube-state-metrics-trusted-k8s-api-exception.yaml': std.manifestYamlDoc([
          {
            macro: 'k8s_containers',
            condition: std.format('or container.image.repository in (registry.%s/kube-state-metrics)', std.extVar('secrets').domain),
            override: {
              condition: 'append',
            },
          },
        ]),
      },
    },
  },
  victoria_metrics: {
    restore:: $._config.restore,
    [if $.monitoring.extra_scrape != null then 'extra_scrape_rendered']:: [
      $.monitoring.extra_scrape[extra_scrape]
      for extra_scrape in std.objectFields($.monitoring.extra_scrape)
    ],
    rules_rendered:: [
      if std.get(group, 'enabled', true) then {
        name: group.name,
        [if std.get(group, 'interval') != null then 'interval']: group.interval,
        rules: group.rules,
      }
      for group in $.monitoring.rules
    ],
    network_policy_server: $._custom.cilium_network_policy.new(
      'victoria-metrics-single',
      'monitoring',
      { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'traefik', 'io.kubernetes.pod.namespace': 'traefik-system' } },
          ],
          toPorts: [
            { ports: [{ port: '8428', protocol: 'TCP' }] },
          ],
        },
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-alert', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '8428', protocol: 'TCP' }] },
          ],
        },
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'perses', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '8428', protocol: 'TCP' }] },
          ],
        },
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '8428', protocol: 'TCP' }] },
          ],
        },
      ],
      egress=[
        {
          toEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'coredns', 'io.kubernetes.pod.namespace': 'kube-system' } },
          ],
          toPorts: [
            { ports: [{ port: '53', protocol: 'ANY' }], rules: { dns: [{ matchPattern: '*' }] } },
          ],
        },
        {
          toEntities: ['kube-apiserver'],
          toPorts: [
            { ports: [{ port: '6443', protocol: 'TCP' }] },
          ],
        },
        {
          toEntities: ['host', 'remote-node'],
          toPorts: [
            { ports: [{ port: '10250', protocol: 'TCP' }] },
          ],
        },
      ] + std.get($.cilium.policy['victoria-metrics-single'], 'egress', []),
    ),
    pvc_server: p.new('victoria-metrics')
                + p.metadata.withNamespace('monitoring')
                + p.spec.withAccessModes(['ReadWriteOnce'])
                + p.spec.withStorageClassName(std.get($.storage.class_with_encryption.metadata, 'name'))
                + p.spec.resources.withRequests({ storage: '20Gi' }),
    ingress_route_alert: $._custom.ingress_route.new('victoria-metrics-alert', 'monitoring', ['websecure'], [
      {
        kind: 'Rule',
        match: std.format('Host(`vm-alert.%s`)', std.extVar('secrets').domain),
        services: [{ name: 'victoria-metrics-alert-server', port: 8880, namespace: 'monitoring' }],
        middlewares: [{ name: 'lan-whitelist', namespace: 'traefik-system' }, { name: 'auth-authelia', namespace: 'traefik-system' }],
      },
    ], true),
    ingress_route_server: $._custom.ingress_route.new('victoria-metrics', 'monitoring', ['websecure'], [
      {
        kind: 'Rule',
        match: std.format('Host(`vm-server.%s`)', std.extVar('secrets').domain),
        services: [{ name: 'victoria-metrics-single-server', port: 8428, namespace: 'monitoring' }],
        middlewares: [{ name: 'lan-whitelist', namespace: 'traefik-system' }, { name: 'auth-authelia', namespace: 'traefik-system' }],
      },
    ], true),
    ingress_route_alertmanager: $._custom.ingress_route.new('alertmanager', 'monitoring', ['websecure'], [
      {
        kind: 'Rule',
        match: std.format('Host(`alertmanager.%s`)', std.extVar('secrets').domain),
        services: [{ name: 'alertmanager', port: 9093, namespace: 'monitoring' }],
        middlewares: [{ name: 'lan-whitelist', namespace: 'traefik-system' }, { name: 'auth-authelia', namespace: 'traefik-system' }],
      },
    ], true),
    network_policy_alert: $._custom.cilium_network_policy.new(
      'victoria-metrics-alert',
      'monitoring',
      {
        matchLabels: {
          'app.kubernetes.io/name': 'victoria-metrics-alert',
          'app.kubernetes.io/instance': 'victoria-metrics-alert',
        },
      },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'traefik', 'io.kubernetes.pod.namespace': 'traefik-system' } },
          ],
          toPorts: [
            { ports: [{ port: '8880', protocol: 'TCP' }] },
          ],
        },
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '8880', protocol: 'TCP' }] },
          ],
        },
      ],
      egress=[
        {
          toEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'coredns', 'io.kubernetes.pod.namespace': 'kube-system' } },
          ],
          toPorts: [
            { ports: [{ port: '53', protocol: 'ANY' }], rules: { dns: [{ matchPattern: '*' }] } },
          ],
        },
        {
          toEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '8428', protocol: 'TCP' }] },
          ],
        },
        {
          toEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'alertmanager', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '9093', protocol: 'TCP' }] },
          ],
        },
      ],
    ),
    helm_alert: $._custom.helm.new('victoria-metrics-alert', 'victoria-metrics-alert', 'https://victoriametrics.github.io/helm-charts/', $._version.victoria_metrics.alert.chart, 'monitoring', {
      serviceAccount: { automountToken: false },
      server: {
        enabled: true,
        image: {
          registry: $._version.victoria_metrics.alert.registry,
          repository: $._version.victoria_metrics.alert.repository,
          tag: $._version.victoria_metrics.alert.tag,
        },
        resources: {
          requests: { memory: '25Mi' },
          limits: { memory: '50Mi' },
        },
        extraArgs: {
          configCheckInterval: '5m',
          'external.url': std.format('https://vm-alert.%s', std.extVar('secrets').domain),
          'external.label': 'source=victoria-metrics',
        },
        datasource: {
          url: 'http://victoria-metrics-single-server.monitoring:8428',
        },
        remote: {
          write: {
            url: 'http://victoria-metrics-single-server.monitoring:8428',
          },
          read: {
            url: 'http://victoria-metrics-single-server.monitoring:8428',
          },
        },
        notifier: {
          alertmanager: {
            url: 'http://alertmanager.monitoring:9093',
          },
        },
        config: {
          alerts: {
            groups: std.prune($.victoria_metrics.rules_rendered),
          },
        },
        podAnnotations: {
          'fluentbit.io/parser': 'victoria-json',
        },
        podSecurityContext: {
          enabled: true,
          seccompProfile: { type: 'RuntimeDefault' },
        },
        securityContext: {
          enabled: true,
          allowPrivilegeEscalation: false,
          readOnlyRootFilesystem: true,
          capabilities: { drop: ['ALL'] },
        },
      },
    }),
    helm_server_values_secret: $._custom.helm.valuesSecret('victoria-metrics-single-values', {
      server: {
        enabled: true,
        image: {
          registry: $._version.victoria_metrics.server.registry,
          repository: $._version.victoria_metrics.server.repository,
          tag: $._version.victoria_metrics.server.tag,
        },
        extraArgs: {
          'promscrape.suppressDuplicateScrapeTargetErrors': true,
          'search.minStalenessInterval': '5m',
          'promscrape.configCheckInterval': '5m',
          retentionPeriod: '4w',
          'search.maxPointsSubqueryPerTimeseries': '500000',
        },
        persistentVolume: {
          enabled: true,
          existingClaim: 'victoria-metrics',
        },
        ingress: { enabled: false },
        resources: {
          requests: { memory: '600M' },
          limits: { memory: '1200M' },
        },
        podAnnotations: {
          'fluentbit.io/parser': 'victoria-json',
        },
        podSecurityContext: {
          enabled: true,
          seccompProfile: { type: 'RuntimeDefault' },
        },
        securityContext: {
          enabled: true,
          allowPrivilegeEscalation: false,
          readOnlyRootFilesystem: true,
          capabilities: { drop: ['ALL'] },
        },
        scrape: {
          enabled: true,
          [if $.victoria_metrics.extra_scrape_rendered != null then 'extraScrapeConfigs']: $.victoria_metrics.extra_scrape_rendered,
          config: {
            scrape_configs: [
              {
                job_name: 'victoriametrics',
                dns_sd_configs: [
                  {
                    names: [
                      'victoria-metrics-alert-server.monitoring.svc.cluster.local',
                      'victoria-metrics-single-server.monitoring.svc.cluster.local',
                      'victoria-logs-alert-victoria-metrics-alert-server.monitoring.svc.cluster.local',
                      'victoria-logs-single-server.monitoring.svc.cluster.local',
                    ],
                    type: 'SRV',
                  },
                ],
              },
              {
                job_name: 'kubernetes-apiservers',
                max_scrape_size: '32MB',
                kubernetes_sd_configs: [
                  { role: 'endpoints' },
                ],
                scheme: 'https',
                tls_config: {
                  ca_file: '/var/run/secrets/kubernetes.io/serviceaccount/ca.crt',
                  insecure_skip_verify: true,
                },
                bearer_token_file: '/var/run/secrets/kubernetes.io/serviceaccount/token',
                relabel_configs: [
                  {
                    source_labels: ['__meta_kubernetes_namespace', '__meta_kubernetes_service_name', '__meta_kubernetes_endpoint_port_name'],
                    action: 'keep',
                    regex: 'default;kubernetes;https',
                  },
                ],
              },
              {
                job_name: 'kubernetes-nodes',
                max_scrape_size: '32MB',
                scheme: 'https',
                tls_config: {
                  ca_file: '/var/run/secrets/kubernetes.io/serviceaccount/ca.crt',
                  insecure_skip_verify: true,
                },
                bearer_token_file: '/var/run/secrets/kubernetes.io/serviceaccount/token',
                kubernetes_sd_configs: [
                  { role: 'node' },
                ],
                relabel_configs: [
                  {
                    action: 'labelmap',
                    regex: '__meta_kubernetes_node_label_(.+)',
                  },
                ],
                // k3s runs kubelet, apiserver, etcd and scheduler in one process on
                // control-plane nodes, so kubelet's own /metrics also exposes the whole
                // embedded control plane's series here - already captured once, correctly,
                // by the kubernetes-apiservers job.
                metric_relabel_configs: [
                  {
                    source_labels: ['__name__'],
                    regex: '(apiserver|etcd|scheduler|workqueue|apiextensions)_.*',
                    action: 'drop',
                  },
                ],
              },
              {
                job_name: 'kubernetes-nodes-cadvisor',
                scheme: 'https',
                tls_config: {
                  ca_file: '/var/run/secrets/kubernetes.io/serviceaccount/ca.crt',
                  insecure_skip_verify: true,
                },
                bearer_token_file: '/var/run/secrets/kubernetes.io/serviceaccount/token',
                kubernetes_sd_configs: [
                  { role: 'node' },
                ],
                metrics_path: '/metrics/cadvisor',
                honor_timestamps: false,
                relabel_configs: [
                  {
                    action: 'labelmap',
                    regex: '__meta_kubernetes_node_label_(.+)',
                  },
                  {
                    source_labels: ['__metrics_path__'],
                    target_label: 'metrics_path',
                  },
                ],
              },
              {
                job_name: 'kubernetes-service-endpoints',
                honor_labels: true,
                scrape_interval: '10s',
                scrape_timeout: '5s',
                kubernetes_sd_configs: [
                  { role: 'endpoints' },
                ],
                bearer_token_file: '/var/run/secrets/kubernetes.io/serviceaccount/token',
                relabel_configs: [
                  {
                    source_labels: ['__meta_kubernetes_service_annotation_prometheus_io_scrape'],
                    action: 'keep',
                    regex: true,
                  },
                  {
                    source_labels: ['__meta_kubernetes_service_annotation_prometheus_io_scheme'],
                    action: 'replace',
                    target_label: '__scheme__',
                    regex: '(https?)',
                  },
                  {
                    source_labels: ['__meta_kubernetes_service_annotation_prometheus_io_path'],
                    action: 'replace',
                    target_label: '__metrics_path__',
                    regex: '(.+)',
                  },
                  {
                    source_labels: ['__address__', '__meta_kubernetes_service_annotation_prometheus_io_port'],
                    action: 'replace',
                    target_label: '__address__',
                    regex: '(.+?)(?::\\d+)?;(\\d+)',
                    replacement: '${1}:${2}',
                  },
                  {
                    action: 'labelmap',
                    regex: '__meta_kubernetes_service_annotation_prometheus_io_param_(.+)',
                    replacement: '__param_${1}',
                  },
                  {
                    action: 'labelmap',
                    regex: '__meta_kubernetes_service_label_(.+)',
                  },
                  {
                    source_labels: ['__meta_kubernetes_namespace'],
                    action: 'replace',
                    target_label: 'namespace',
                  },
                  {
                    source_labels: ['__meta_kubernetes_service_name'],
                    action: 'replace',
                    target_label: 'service',
                  },
                  {
                    source_labels: ['__meta_kubernetes_pod_node_name'],
                    action: 'replace',
                    target_label: 'node',
                  },
                ],
              },
              {
                job_name: 'kubernetes-services',
                honor_labels: true,
                metrics_path: '/probe',
                params: {
                  module: ['http_2xx'],
                },
                kubernetes_sd_configs: [
                  { role: 'service' },
                ],
                bearer_token_file: '/var/run/secrets/kubernetes.io/serviceaccount/token',
                relabel_configs: [
                  {
                    source_labels: ['__meta_kubernetes_service_annotation_prometheus_io_probe'],
                    action: 'keep',
                    regex: true,
                  },
                  {
                    source_labels: ['__address__'],
                    target_label: '__param_target',
                  },
                  {
                    target_label: '__address__',
                    replacement: 'blackbox',
                  },
                  {
                    source_labels: ['__param_target'],
                    target_label: 'instance',
                  },
                  {
                    action: 'labelmap',
                    regex: '__meta_kubernetes_service_label_(.+)',
                  },
                  {
                    source_labels: ['__meta_kubernetes_namespace'],
                    target_label: 'namespace',
                  },
                  {
                    source_labels: ['__meta_kubernetes_service_name'],
                    target_label: 'service',
                  },
                ],
              },
              {
                job_name: 'kubernetes-pods-insecure',
                honor_labels: true,
                kubernetes_sd_configs: [
                  { role: 'pod' },
                ],
                scheme: 'https',
                tls_config: {
                  insecure_skip_verify: true,
                },
                bearer_token_file: '/var/run/secrets/kubernetes.io/serviceaccount/token',
                relabel_configs: [
                  {
                    source_labels: ['__meta_kubernetes_pod_annotation_prometheus_io_scrape'],
                    action: 'keep',
                    regex: true,
                  },
                  {
                    source_labels: ['__meta_kubernetes_pod_annotation_prometheus_io_insecure_skip_verify'],
                    action: 'keep',
                    regex: true,
                  },
                  {
                    action: 'drop',
                    source_labels: ['__meta_kubernetes_pod_container_init'],
                    regex: true,
                  },
                  {
                    source_labels: ['__meta_kubernetes_pod_annotation_prometheus_io_scheme'],
                    action: 'replace',
                    regex: '(https?)',
                    target_label: '__scheme__',
                  },
                  {
                    source_labels: ['__meta_kubernetes_pod_annotation_prometheus_io_path'],
                    action: 'replace',
                    target_label: '__metrics_path__',
                    regex: '(.+)',
                  },
                  {
                    source_labels: ['__address__', '__meta_kubernetes_pod_annotation_prometheus_io_port'],
                    action: 'replace',
                    regex: '(.+?)(?::\\d+)?;(\\d+)',
                    replacement: '${1}:${2}',
                    target_label: '__address__',
                  },
                  {
                    action: 'labelmap',
                    regex: '__meta_kubernetes_pod_annotation_prometheus_io_param_(.+)',
                    replacement: '__param_${1}',
                  },
                  {
                    action: 'labelmap',
                    regex: '__param_(.+)',
                    replacement: 'param_${1}',
                  },
                  {
                    action: 'labelmap',
                    regex: '__meta_kubernetes_pod_label_(.+)',
                  },
                  {
                    source_labels: ['__meta_kubernetes_namespace'],
                    action: 'replace',
                    target_label: 'namespace',
                  },
                  {
                    source_labels: ['__meta_kubernetes_pod_name'],
                    action: 'replace',
                    target_label: 'pod',
                  },
                  {
                    source_labels: ['__meta_kubernetes_pod_phase'],
                    regex: 'Pending|Succeeded|Failed|Completed',
                    action: 'drop',
                  },
                ],
              },
              {
                job_name: 'kubernetes-pods',
                honor_labels: true,
                kubernetes_sd_configs: [
                  { role: 'pod' },
                ],
                bearer_token_file: '/var/run/secrets/kubernetes.io/serviceaccount/token',
                relabel_configs: [
                  {
                    source_labels: ['__meta_kubernetes_pod_annotation_prometheus_io_scrape'],
                    action: 'keep',
                    regex: true,
                  },
                  {
                    source_labels: ['__meta_kubernetes_pod_annotation_prometheus_io_insecure_skip_verify'],
                    action: 'drop',
                    regex: true,
                  },
                  {
                    action: 'drop',
                    source_labels: ['__meta_kubernetes_pod_container_init'],
                    regex: true,
                  },
                  {
                    source_labels: ['__meta_kubernetes_pod_annotation_prometheus_io_scheme'],
                    action: 'replace',
                    regex: '(https?)',
                    target_label: '__scheme__',
                  },
                  {
                    source_labels: ['__meta_kubernetes_pod_annotation_prometheus_io_path'],
                    action: 'replace',
                    target_label: '__metrics_path__',
                    regex: '(.+)',
                  },
                  {
                    source_labels: ['__address__', '__meta_kubernetes_pod_annotation_prometheus_io_port'],
                    action: 'replace',
                    regex: '(.+?)(?::\\d+)?;(\\d+)',
                    replacement: '${1}:${2}',
                    target_label: '__address__',
                  },
                  {
                    action: 'labelmap',
                    regex: '__meta_kubernetes_pod_annotation_prometheus_io_param_(.+)',
                    replacement: '__param_${1}',
                  },
                  {
                    action: 'labelmap',
                    regex: '__param_(.+)',
                    replacement: 'param_${1}',
                  },
                  {
                    action: 'labelmap',
                    regex: '__meta_kubernetes_pod_label_(.+)',
                  },
                  {
                    source_labels: ['__meta_kubernetes_namespace'],
                    action: 'replace',
                    target_label: 'namespace',
                  },
                  {
                    source_labels: ['__meta_kubernetes_pod_name'],
                    action: 'replace',
                    target_label: 'pod',
                  },
                  {
                    source_labels: ['__meta_kubernetes_pod_phase'],
                    regex: 'Pending|Succeeded|Failed|Completed',
                    action: 'drop',
                  },
                ],
              },
            ],
          },
        },
      },
    }),
    helm_server: $._custom.helm.new('victoria-metrics-single', 'victoria-metrics-single', 'https://victoriametrics.github.io/helm-charts/', $._version.victoria_metrics.server.chart, 'monitoring', valuesSecretObj=self.helm_server_values_secret),
    helm_blackbox_exporter: $._custom.helm.new('prometheus-blackbox-exporter', 'prometheus-blackbox-exporter', 'https://prometheus-community.github.io/helm-charts', $._version.blackbox_exporter.chart, 'monitoring', {
      podSecurityContext: { seccompProfile: { type: 'RuntimeDefault' } },
      image: {
        registry: $._version.blackbox_exporter.registry,
        repository: $._version.blackbox_exporter.repository,
        tag: $._version.blackbox_exporter.tag,
      },
      securityContext: {
        allowPrivilegeEscalation: false,
        readOnlyRootFilesystem: true,
        runAsNonRoot: true,
        capabilities: {
          drop: ['ALL'],
          add: ['NET_RAW'],
        },
      },
      podAnnotations: {
        'fluentbit.io/parser': 'logfmt',
      },
      resources: {
        requests: { memory: '16Mi', cpu: '20m' },
        limits: { memory: '32Mi', cpu: '50m' },
      },
      config: {
        modules: {
          icmp: {
            prober: 'icmp',
            timeout: '2s',
            icmp: {
              preferred_ip_protocol: 'ip4',
            },
          },
        },
      },
    }),
    network_policy_alertmanager: $._custom.cilium_network_policy.new(
      'alertmanager',
      'monitoring',
      { matchLabels: { 'app.kubernetes.io/name': 'alertmanager' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'traefik', 'io.kubernetes.pod.namespace': 'traefik-system' } },
          ],
          toPorts: [
            { ports: [{ port: '9093', protocol: 'TCP' }] },
          ],
        },
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-alert', 'io.kubernetes.pod.namespace': 'monitoring' } },
            { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '9093', protocol: 'TCP' }] },
          ],
        },
      ],
      egress=[
        {
          toEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'coredns', 'io.kubernetes.pod.namespace': 'kube-system' } },
          ],
          toPorts: [
            { ports: [{ port: '53', protocol: 'ANY' }], rules: { dns: [{ matchPattern: '*' }] } },
          ],
        },
        {
          toFQDNs: [
            { matchName: std.extVar('secrets').smtp.server },
          ],
          toPorts: [
            { ports: [{ port: std.toString(std.extVar('secrets').smtp.port), protocol: 'TCP' }] },
          ],
        },
        {
          toEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'dmh-victoria-metrics', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '8080', protocol: 'TCP' }] },
          ],
        },
      ],
    ),
    helm_alertmanager_values_secret: $._custom.helm.valuesSecret('alertmanager-values', {
      automountServiceAccountToken: false,
      image: {
        repository: std.splitLimitR($._version.alertmanager.image, ':', 1)[0],
        tag: std.splitLimitR($._version.alertmanager.image, ':', 1)[1],
      },
      resources: {
        requests: { memory: '32Mi' },
        limits: { memory: '64Mi' },
      },
      baseURL: std.format('https://alertmanager.%s', std.extVar('secrets').domain),
      enabled: true,
      persistence: {
        enabled: true,
        storageClass: std.get($.storage.class_with_encryption.metadata, 'name'),
        size: '128Mi',
      },
      configmapReload: {
        enabled: true,
        image: {
          repository: std.splitLimitR($._version.alertmanager.reloader, ':', 1)[0],
          tag: std.splitLimitR($._version.alertmanager.reloader, ':', 1)[1],
        },
        resources: {
          requests: { memory: '30Mi' },
          limits: { memory: '70Mi' },
        },
        securityContext: {
          allowPrivilegeEscalation: false,
          readOnlyRootFilesystem: true,
          capabilities: { drop: ['ALL'] },
        },
      },
      podAnnotations: {
        'fluentbit.io/parser': 'logfmt',
        'prometheus.io/scrape': 'true',
        'prometheus.io/port': '9093',
      },
      securityContext: {
        allowPrivilegeEscalation: false,
        readOnlyRootFilesystem: true,
        capabilities: { drop: ['ALL'] },
        runAsNonRoot: true,
      },
      podSecurityContext: {
        fsGroup: 65534,
        seccompProfile: { type: 'RuntimeDefault' },
      },
      config: {
        global: {},
        receivers: [
          {
            name: 'default-receiver',
            email_configs: [
              {
                auth_password: std.extVar('secrets').smtp.password,
                auth_username: std.extVar('secrets').smtp.username,
                from: std.format('alertmanager@%s', std.extVar('secrets').domain),
                headers: {
                  subject: |||
                    [{{ .Status | toUpper }}{{ if eq .Status "firing" }}:{{ .Alerts.Firing | len }}{{ end }}]{{ range .Alerts }} {{ .Labels.alertname }}/{{ .Labels.severity | toUpper }}/{{ .Status }}{{ end }}'
                  |||,
                },
                require_tls: true,
                send_resolved: true,
                smarthost: std.format('%s:%d', [std.extVar('secrets').smtp.server, std.extVar('secrets').smtp.port]),
                to: std.extVar('secrets').mail,
              },
            ],
          },
          {
            name: 'dmh',
            webhook_configs: [
              {
                send_resolved: false,
                url: 'http://dmh-victoria-metrics.monitoring:8080/api/alive',
                timeout: '3s',
              },
            ],
          },
        ],
        route: {
          group_wait: '10s',
          group_interval: '5m',
          group_by: ['service'],
          receiver: 'default-receiver',
          repeat_interval: '24h',
          routes: [
            {
              receiver: 'dmh',
              matchers: [
                'service="dmh-watchdog"',
              ],
              group_wait: '10s',
              group_interval: '1m',
              repeat_interval: '5m',
            },
          ],
        },
        inhibit_rules: [
          { equal: ['service'], source_matchers: ['severity = critical', 'service !~ system|k8s'], target_matchers: ['severity = warning'] },
          { equal: ['service'], source_matchers: ['severity = warning', 'service !~ system|k8s'], target_matchers: ['severity = info'] },
        ],
      },
    }),
    helm_alertmanager: $._custom.helm.new('alertmanager', 'alertmanager', 'https://prometheus-community.github.io/helm-charts', $._version.alertmanager.chart, 'monitoring', valuesSecretObj=self.helm_alertmanager_values_secret),
    network_policy_kube_state_metrics: $._custom.cilium_network_policy.new(
      'kube-state-metrics',
      'monitoring',
      { matchLabels: { 'app.kubernetes.io/name': 'kube-state-metrics' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '8080', protocol: 'TCP' }, { port: '8081', protocol: 'TCP' }] },
          ],
        },
      ],
      egress=[
        {
          toEntities: ['kube-apiserver'],
          toPorts: [
            { ports: [{ port: '6443', protocol: 'TCP' }] },
          ],
        },
      ],
    ),
    network_policy_blackbox_exporter: $._custom.cilium_network_policy.new(
      'prometheus-blackbox-exporter',
      'monitoring',
      { matchLabels: { 'app.kubernetes.io/name': 'prometheus-blackbox-exporter' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '9115', protocol: 'TCP' }] },
          ],
        },
      ],
      egress=[
        {
          toCIDR: [
            $._config.network.mgmt,
            $._config.network.lan,
            $._config.network.iot,
          ],
          icmps: [
            { fields: [{ family: 'IPv4', type: 'EchoRequest' }] },
          ],
        },
        {
          toEntities: ['host', 'remote-node'],
          icmps: [
            { fields: [{ family: 'IPv4', type: 'EchoRequest' }] },
          ],
        },
      ],
    ),
    helm_kube_state_metrics: $._custom.helm.new('kube-state-metrics', 'kube-state-metrics', 'https://prometheus-community.github.io/helm-charts', $._version.kube_state_metrics.chart, 'monitoring', {
      image: {
        registry: $._version.kube_state_metrics.registry,
        repository: $._version.kube_state_metrics.repository,
        tag: $._version.kube_state_metrics.tag,
      },
      resources: {
        requests: { memory: '64Mi' },
        limits: { memory: '128Mi' },
      },
      containerSecurityContext: {
        readOnlyRootFilesystem: true,
        allowPrivilegeEscalation: false,
        capabilities: { drop: ['ALL'] },
      },
    }),
    helm_node_exporter: $._custom.helm.new('prometheus-node-exporter', 'prometheus-node-exporter', 'https://prometheus-community.github.io/helm-charts', $._version.node_exporter.chart, 'monitoring', {
      securityContext: { seccompProfile: { type: 'RuntimeDefault' } },
      image: {
        registry: $._version.node_exporter.registry,
        repository: $._version.node_exporter.repository,
        tag: $._version.node_exporter.tag,
      },
      resources: {
        requests: { memory: '32Mi' },
        limits: { memory: '64Mi' },
      },
      podAnnotations: {
        'fluentbit.io/parser': 'logfmt',
      },
      containerSecurityContext: {
        readOnlyRootFilesystem: true,
        allowPrivilegeEscalation: false,
        capabilities: { drop: ['ALL'] },
      },
    }),
    network_policy_metrics_server: $._custom.cilium_network_policy.new(
      'metrics-server',
      'kube-system',
      { matchLabels: { 'k8s-app': 'metrics-server' } },
      ingress=[
        {
          fromEntities: ['host', 'remote-node'],
          toPorts: [
            { ports: [{ port: '10250', protocol: 'TCP' }] },
          ],
        },
      ],
      egress=[
        {
          toEntities: ['kube-apiserver'],
          toPorts: [
            { ports: [{ port: '6443', protocol: 'TCP' }] },
          ],
        },
        {
          toEntities: ['host', 'remote-node'],
          toPorts: [
            { ports: [{ port: '10250', protocol: 'TCP' }] },
          ],
        },
      ],
    ),
    network_policy_dmh: $._custom.cilium_network_policy.new(
      'dmh-victoria-metrics',
      'monitoring',
      { matchLabels: { 'app.kubernetes.io/name': 'dmh-victoria-metrics' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'alertmanager', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '8080', protocol: 'TCP' }] },
          ],
        },
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '8080', protocol: 'TCP' }] },
          ],
        },
      ],
      egress=[
        {
          toEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'coredns', 'io.kubernetes.pod.namespace': 'kube-system' } },
          ],
          toPorts: [
            { ports: [{ port: '53', protocol: 'ANY' }], rules: { dns: [{ matchPattern: '*' }] } },
          ],
        },
        {
          toCIDRSet: [
            { cidr: '0.0.0.0/0', except: $._config.cilium_network_local },
          ],
          toPorts: [
            { ports: [{ port: '443', protocol: 'TCP' }] },
          ],
        },
        {
          toFQDNs: [
            { matchName: std.extVar('secrets').smtp.server },
          ],
          toPorts: [
            { ports: [{ port: std.toString(std.extVar('secrets').smtp.port), protocol: 'TCP' }] },
          ],
        },
      ],
    ),
    pvc_dmh: p.new('dmh-victoria-metrics')
             + p.metadata.withNamespace('monitoring')
             + p.spec.withAccessModes(['ReadWriteOnce'])
             + p.spec.withStorageClassName(std.get($.storage.class_with_encryption.metadata, 'name'))
             + p.spec.resources.withRequests({ storage: '50Mi' }),
    cronjob_backup: $._custom.cronjob_backup.new('dmh-victoria-metrics', 'monitoring', '10 05 * * *', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose backup .']
    )], 'dmh-victoria-metrics'),
    cronjob_restore: $._custom.cronjob_restore.new('dmh-victoria-metrics', 'monitoring', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose restore latest --target .']
    )], 'dmh-victoria-metrics'),
    service: s.new('dmh-victoria-metrics', { 'app.kubernetes.io/name': 'dmh-victoria-metrics' }, [v1.servicePort.withPort(8080) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('http')])
             + s.metadata.withNamespace('monitoring')
             + s.metadata.withLabels({ 'app.kubernetes.io/name': 'dmh-victoria-metrics' }),
    config: v1.secret.new('dmh-victoria-metrics-config', {
              'config.yaml': std.base64(std.manifestYamlDoc({
                components: ['dmh', 'vault'],
                auth: { enabled: false },
                state: { file: '/data/state.json' },
                vault: { file: '/data/vault.json', key: std.extVar('secrets').dmh.vault.key },
                action: { process_unit: 'minute' },
                remote_vault: {
                  client_uuid: 'dmh-victoria-metrics',
                  url: 'http://127.0.0.1:8080',
                },
                execute: {
                  plugin: {
                    bulksms: { routing_group: 'premium', token: { id: std.extVar('secrets').dmh.execute.plugin.bulksms.token.id, secret: std.extVar('secrets').dmh.execute.plugin.bulksms.token.secret } },
                    mail: {
                      username: std.extVar('secrets').smtp.username,
                      password: std.extVar('secrets').smtp.password,
                      server: std.extVar('secrets').smtp.server,
                      from: std.format('dmh-victoria-metrics@%s', std.extVar('secrets').domain),
                      tls_policy: 'tls_mandatory',
                    },
                  },
                },
              })),
            })
            + v1.secret.metadata.withNamespace('monitoring'),
    deployment: d.new('dmh-victoria-metrics',
                      if $.victoria_metrics.restore then 0 else 1,
                      [
                        c.new('dmh', $._version.dmh.image)
                        + c.withImagePullPolicy('IfNotPresent')
                        + c.withPorts([
                          v1.containerPort.newNamed(8080, 'http'),
                        ])
                        + c.withEnvMap({
                          TZ: $._config.tz,
                          DMH_CONFIG_FILE: '/config/config.yaml',
                        })
                        + c.resources.withRequests({ memory: '16Mi', cpu: '20m' })
                        + c.resources.withLimits({ memory: '32Mi', cpu: '40m' })
                        + c.securityContext.withAllowPrivilegeEscalation(false)
                        + c.securityContext.withReadOnlyRootFilesystem(true)
                        + c.securityContext.capabilities.withDrop('all')
                        + c.readinessProbe.httpGet.withPath('/ready')
                        + c.readinessProbe.httpGet.withPort(8080)
                        + c.readinessProbe.withInitialDelaySeconds(5)
                        + c.readinessProbe.withPeriodSeconds(5)
                        + c.readinessProbe.withTimeoutSeconds(1)
                        + c.livenessProbe.httpGet.withPath('/healthz')
                        + c.livenessProbe.httpGet.withPort(8080)
                        + c.livenessProbe.withInitialDelaySeconds(5)
                        + c.livenessProbe.withPeriodSeconds(5),
                      ],
                      { 'app.kubernetes.io/name': 'dmh-victoria-metrics' })
                + d.metadata.withAnnotations({ 'reloader.stakater.com/auto': 'true' })
                + d.secretVolumeMount('dmh-victoria-metrics-config', '/config/', volumeMountMixin={})
                + d.pvcVolumeMount('dmh-victoria-metrics', '/data', false, {})
                + d.spec.strategy.withType('Recreate')
                + d.metadata.withNamespace('monitoring')
                + d.spec.template.spec.securityContext.withFsGroup(1000)
                + d.spec.template.spec.withTerminationGracePeriodSeconds(3)
                + d.spec.template.metadata.withAnnotations({
                  'prometheus.io/scrape': 'true',
                  'prometheus.io/port': '8080',
                })
                + d.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault')
                + d.spec.template.spec.withAutomountServiceAccountToken(false),
  },
}
