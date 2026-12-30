{
  local v1 = $.k.core.v1,
  local s = v1.service,
  local c = v1.container,
  local d = $.k.apps.v1.deployment,
  local servers = std.extVar('secrets').waf.server,
  local serverOpt(name, key, default) = std.get(servers[name], key, default),
  local caddy_config =
    local corazaDirectives(name) = std.join('\n', [
      'Include @coraza.conf-recommended',
      'Include @crs-setup.conf.example',
      'SecRuleEngine On',
      'SecRequestBodyAccess On',
      'SecResponseBodyAccess On',
      'SecUploadKeepFiles Off',
      'SecAuditEngine On',
      'SecDebugLogLevel 0',
      'SecAuditLogParts AIJDHZ',
      'SecAuditEngine RelevantOnly',
      'SecAuditLogFormat JSON',
      'SecAuditLog /dev/stdout',
      'SecRequestBodyLimit 20971520',
      'SecRequestBodyNoFilesLimit 131072',
      'SecRequestBodyLimitAction ProcessPartial',
      'SecResponseBodyLimit 1048576',
      'SecPcreMatchLimit 100000',
      'SecPcreMatchLimitRecursion 100000',
      'SecAction "id:900000,phase:1,nolog,pass,t:none,setvar:tx.blocking_paranoia_level=1,setvar:tx.detection_paranoia_level=1"',
      'SecAction "id:900110,phase:1,nolog,pass,t:none,setvar:tx.inbound_anomaly_score_threshold=5,setvar:tx.outbound_anomaly_score_threshold=4"',
    ] + std.get(servers[name], 'rules_before', []) + [
      'Include @owasp_crs/*.conf',
    ] + std.get(servers[name], 'rules', []));
    local geoDb = '/usr/share/GeoIP/GeoLite2-Country.mmdb';
    local geoGate(name) =
      if std.get(servers[name], 'geo', null) == null then []
      else [{
        match: [{ not: [
          { geoip_country: { db: geoDb } + servers[name].geo },
        ] + [
          { geoip_country: { db: geoDb } + g.geo, path: g.paths }
          for g in std.get(servers[name], 'geo_paths', [])
        ] }],
        handle: [
          { handler: 'log_append', key: 'geo_country', value: '{geoip.country}' },
          { handler: 'log_append', key: 'block_reason', value: 'geo-country' },
          { handler: 'static_response', status_code: 403 },
        ],
        terminal: true,
      }];
    local vhost(name) = {
      match: [{ host: [servers[name].domain] }],
      terminal: true,
      handle: [{
        handler: 'subroute',
        routes: geoGate(name) + [{ handle: [
          { handler: 'log_append', key: 'geo_country', value: '{geoip.country}' },
          // { handler: 'timeouts', read_timeout: serverOpt(name, 'client_read_timeout', '15s'), write_timeout: serverOpt(name, 'client_write_timeout', '15s') },
          { handler: 'request_body', max_size: serverOpt(name, 'client_request_body', 1048576) },
          { handler: 'rate_limit', rate_limits: {
            [name + '_burst']: { key: '{http.request.remote.host}', window: '1s', max_events: serverOpt(name, 'req_burst', 15) },
            [name + '_sustained']: { key: '{http.request.remote.host}', window: '60s', max_events: serverOpt(name, 'req_sustained', 300) },
          } },
          { handler: 'waf', load_owasp_crs: true, directives: corazaDirectives(name) },
          {
            handler: 'reverse_proxy',
            upstreams: [{ dial: 'traefik.traefik-system.svc.cluster.local:443' }],
            headers: { request: {
              set: {
                Host: ['{http.request.host}'],
                'X-Forwarded-For': ['{http.request.remote.host}'],
                'X-Forwarded-Proto': ['{http.request.scheme}'],
                'X-Forwarded-Port': ['{http.request.local.port}'],
              },
              delete: ['Proxy'],
            } },
            transport: {
              protocol: 'http',
              tls: { insecure_skip_verify: true },
              dial_timeout: serverOpt(name, 'proxy_dial_timeout', '5s'),
              read_timeout: serverOpt(name, 'proxy_read_timeout', '30s'),
              write_timeout: serverOpt(name, 'proxy_write_timeout', '30s'),
            },
          },
        ] }],
      }],
    };
    {
      admin: { disabled: true },
      storage: { module: 'file_system', root: '/tmp/caddy' },
      logging: { logs: {
        default: { level: 'INFO', encoder: { format: 'json' }, exclude: ['http.handlers.waf'] },
        waf: { level: 'INFO', encoder: { format: 'json' }, include: ['http.handlers.waf'] },
      } },
      apps: {
        http: {
          metrics: { per_host: true },
          servers: {
            waf: {
              listen: [':443'],
              protocols: ['h1', 'h2'],
              automatic_https: { disable: true },
              read_header_timeout: '5s',
              idle_timeout: '60s',
              logs: {},
              tls_connection_policies: [{ protocol_min: 'tls1.3' }],
              routes: [{
                handle: [
                  { handler: 'headers', response: { deferred: true, delete: ['Server', 'X-Powered-By', 'Via'] } },
                  { handler: 'subroute', routes: [vhost(name) for name in std.objectFields(servers)] },
                  { handler: 'log_append', key: 'block_reason', value: 'unconfigured-host' },
                  { handler: 'static_response', status_code: 403 },
                ],
              }],
            },
            health: {
              listen: [':80'],
              automatic_https: { disable: true },
              routes: [
                { match: [{ path: ['/healthz'] }], handle: [{ handler: 'static_response', status_code: 200, body: 'OK' }] },
                { match: [{ path: ['/metrics'] }], handle: [{ handler: 'metrics' }] },
              ],
            },
          },
        },
        tls: { certificates: { load_files: [
          { certificate: cert.dir + '/tls.crt', key: cert.dir + '/tls.key' }
          for cert in $.waf.certs_sorted
        ] } },
      },
    },
  cilium+: {
    policy+: {
      traefik+: {
        ingress+:: [
          { fromEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'waf', 'io.kubernetes.pod.namespace': 'home-infra' } }], toPorts: [{ ports: [{ port: '8443', protocol: 'TCP' }] }] },
        ],
      },
      'victoria-metrics-single'+: {
        egress+:: [
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'waf', 'io.kubernetes.pod.namespace': 'home-infra' } }], toPorts: [{ ports: [{ port: '80', protocol: 'TCP' }] }] },
        ],
      },
    },
  },
  monitoring+: {
    rules+:: [
      {
        name: 'waf',
        rules: [
          {
            alert: 'WAF5XXErrors',
            expr: 'sum by (host) (rate(caddy_http_request_duration_seconds_count{server="waf", code=~"5.."}[5m])) / sum by (host) (rate(caddy_http_request_duration_seconds_count{server="waf"}[5m])) > 0.05',
            labels: { service: 'waf', severity: 'info' },
            annotations: { summary: '5XX error ratio on waf for {{ $labels.host }}' },
          },
          {
            alert: 'WAF4XXErrors',
            expr: 'sum by (host) (rate(caddy_http_request_duration_seconds_count{server="waf", code=~"4(0[0-3]|0[5-9]|[1-9][0-9])"}[5m])) / sum by (host) (rate(caddy_http_request_duration_seconds_count{server="waf"}[5m])) > 0.1 and sum by (host) (rate(caddy_http_request_duration_seconds_count{server="waf"}[5m])) > 0.1',
            labels: { service: 'waf', severity: 'info' },
            annotations: { summary: '4XX error ratio on waf for {{ $labels.host }}' },
          },
        ],
      },
    ],
  },
  waf: {
    certs:: [
      {
        secret: std.strReplace(std.split(servers[server_name].cert_dir, '/')[2], '.', '-') + '-tls',
        dir: servers[server_name].cert_dir,
      }
      for server_name in std.objectFields(servers)
    ],
    certs_sorted:: std.uniq(std.sort($.waf.certs, function(x) x.dir), function(x) x.dir),
    network_policy: $._custom.cilium_network_policy.new(
      'waf',
      'home-infra',
      { matchLabels: { 'app.kubernetes.io/name': 'waf' } },
      ingress=[
        { fromEntities: ['world'], toPorts: [{ ports: [{ port: '443', protocol: 'TCP' }] }] },
        {
          fromEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } }],
          toPorts: [{ ports: [{ port: '80', protocol: 'TCP' }] }],
        },
      ],
      egress=[
        {
          toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'coredns', 'io.kubernetes.pod.namespace': 'kube-system' } }],
          toPorts: [{ ports: [{ port: '53', protocol: 'ANY' }], rules: { dns: [{ matchPattern: '*' }] } }],
        },
        {
          toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'traefik', 'io.kubernetes.pod.namespace': 'traefik-system' } }],
          toPorts: [{ ports: [{ port: '8443', protocol: 'TCP' }] }],
        },
      ],
    ),
    service: s.new(
               'waf',
               { 'app.kubernetes.io/name': 'waf' },
               [v1.servicePort.withPort(443) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('https')]
             )
             + s.metadata.withNamespace('home-infra')
             + s.metadata.withLabels({ 'app.kubernetes.io/name': 'waf' })
             + s.metadata.withAnnotations({ 'lbipam.cilium.io/ips': $._config.vip.waf })
             + s.spec.withType('LoadBalancer')
             + s.spec.withExternalTrafficPolicy('Local')
             + s.spec.withPublishNotReadyAddresses(false),
    config: v1.configMap.new('waf-config', { 'caddy.json': std.manifestJsonEx(caddy_config, '  ') })
            + v1.configMap.metadata.withNamespace('home-infra'),
    deployment: d.new('waf',
                      1,
                      [
                        c.new('waf', $._version.waf.image)
                        + c.withImagePullPolicy('IfNotPresent')
                        + c.withPorts([v1.containerPort.newNamed(80, 'http'), v1.containerPort.newNamed(443, 'https')])
                        + c.withEnvMap({ TZ: $._config.tz })
                        + c.withVolumeMountsMixin([
                          v1.volumeMount.new(cert.secret, cert.dir)
                          for cert in $.waf.certs_sorted
                        ])
                        + c.resources.withRequests({ memory: '200M', cpu: '150m' })
                        + c.resources.withLimits({ memory: '200M', cpu: '150m' })
                        + c.securityContext.withRunAsNonRoot(true)
                        + c.securityContext.withRunAsUser(65532)
                        + c.securityContext.withAllowPrivilegeEscalation(false)
                        + c.securityContext.withReadOnlyRootFilesystem(true)
                        + c.securityContext.capabilities.withAdd(['NET_BIND_SERVICE'])
                        + c.securityContext.capabilities.withDrop('all')
                        + c.livenessProbe.httpGet.withPath('/healthz')
                        + c.livenessProbe.httpGet.withPort('http')
                        + c.livenessProbe.withInitialDelaySeconds(10)
                        + c.livenessProbe.withPeriodSeconds(10)
                        + c.livenessProbe.withTimeoutSeconds(2),
                      ],
                      { 'app.kubernetes.io/name': 'waf' })
                + d.configVolumeMount('waf-config', '/etc/caddy', {})
                + d.emptyVolumeMount('tmp', '/tmp', volumeMixin=v1.volume.emptyDir.withSizeLimit('5G'))
                + d.spec.strategy.withType('RollingUpdate')
                + d.metadata.withNamespace('home-infra')
                + d.spec.template.spec.withTerminationGracePeriodSeconds(3)
                + d.spec.template.spec.withVolumesMixin([
                  v1.volume.fromSecret(cert.secret, cert.secret)
                  for cert in $.waf.certs_sorted
                ])
                + d.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault')
                + d.spec.template.spec.withAutomountServiceAccountToken(false)
                + d.spec.template.metadata.withAnnotations({ 'prometheus.io/scrape': 'true', 'prometheus.io/port': '80' })
                + d.metadata.withAnnotationsMixin({ 'reloader.stakater.com/auto': 'true' }),
  },
}
