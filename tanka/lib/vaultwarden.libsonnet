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
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'vaultwarden', 'io.kubernetes.pod.namespace': 'self-hosted' } }], toPorts: [{ ports: [{ port: '80', protocol: 'TCP' }] }] },
        ],
      },
    },
  },
  logging+: {
    rules+:: [
      {
        name: 'vaultwarden',
        interval: '1m',
        rules: [
          {
            alert: 'VaultwardenFailedLogin',
            expr: '_time:5m kubernetes__container_name: "vaultwarden" and i("username or password is incorrect") | stats by (kubernetes__pod_name) count() as log_count | filter log_count :> 0',
            labels: { service: 'vaultwarden', severity: 'info' },
            annotations: {
              summary: 'Failed login attempts on {{ index $labels "kubernetes__pod_name" }}',
            },
          },
          {
            alert: 'VaultwardenDBError',
            expr: '_time:5m kubernetes__container_name: "vaultwarden" and i("DatabaseError") | stats by (kubernetes__pod_name) count() as log_count | filter log_count :> 0',
            labels: { service: 'vaultwarden', severity: 'critical' },
            annotations: {
              summary: 'Database issues reported on {{ index $labels "kubernetes__pod_name" }}',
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
            std.format('vaultwarden.%s', std.extVar('secrets').domain),
          ],
          subject: 'group:vaultwarden-admin',
          policy: 'two_factor',
        },
      },
    ],
  },
  vaultwarden: {
    restore:: $._config.restore,
    network_policy: $._custom.cilium_network_policy.new(
      'vaultwarden',
      'self-hosted',
      { matchLabels: { 'app.kubernetes.io/name': 'vaultwarden' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'traefik', 'io.kubernetes.pod.namespace': 'traefik-system' } },
          ],
          toPorts: [
            { ports: [{ port: '80', protocol: 'TCP' }] },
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
      ],
    ),
    pvc: p.new('vaultwarden')
         + p.metadata.withNamespace('self-hosted')
         + p.spec.withAccessModes(['ReadWriteOnce'])
         + p.spec.withStorageClassName(std.get($.storage.class_with_encryption.metadata, 'name'))
         + p.spec.resources.withRequests({ storage: '512Mi' }),
    cronjob_backup: $._custom.cronjob.new('vaultwarden-backup',
                                          'self-hosted',
                                          '40 03,11,19 * * *',
                                          [
                                            c.new('backup', $._version.restic.image)
                                            + c.withVolumeMounts([
                                              v1.volumeMount.new('ssh', '/root/.ssh', false),
                                              v1.volumeMount.new('vaultwarden-data', '/data', false),
                                              v1.volumeMount.new('tmp', '/tmp', false),
                                            ])
                                            + c.withEnvFrom(v1.envFromSource.secretRef.withName('restic-secrets-default'))
                                            + c.withEnvMap({
                                              RESTIC_CACHE_DIR: '/tmp/restic-cache',
                                            })
                                            + c.securityContext.withReadOnlyRootFilesystem(true)
                                            + c.withCommand([
                                              '/bin/sh',
                                              '-ec',
                                              std.join('\n', [
                                                'cd /data',
                                                'restic --verbose backup .',
                                              ]),
                                            ]),
                                          ],
                                          [
                                            c.new('pre-backup', $._version.vaultwarden.image)
                                            + c.withVolumeMounts([
                                              v1.volumeMount.new('vaultwarden-data', '/data', false),
                                            ])
                                            + c.securityContext.withReadOnlyRootFilesystem(true)
                                            + c.withCommand([
                                              '/bin/sh',
                                              '-ec',
                                              std.join('\n', [
                                                '/vaultwarden backup',
                                                'find /data -type f -name db_\\*_\\*.sqlite3 -mtime +30 -delete',
                                              ]),
                                            ]),
                                          ])
                    + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withHostname('vaultwarden')
                    + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                      v1.volume.fromSecret('ssh', 'restic-ssh-default') + $.k.core.v1.volume.secret.withDefaultMode(256),
                      v1.volume.fromPersistentVolumeClaim('vaultwarden-data', 'vaultwarden'),
                      { name: 'tmp', emptyDir: {} },
                    ])
                    + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.affinity.podAffinity.withRequiredDuringSchedulingIgnoredDuringExecution(
                      v1.podAffinityTerm.withTopologyKey('kubernetes.io/hostname')
                      + v1.podAffinityTerm.labelSelector.withMatchExpressions(
                        { key: 'app.kubernetes.io/name', operator: 'In', values: ['vaultwarden'] }
                      )
                    ),
    cronjob_restore: $._custom.cronjob_restore.new('vaultwarden', 'self-hosted', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose restore latest --target .']
    )], 'vaultwarden'),
    ingress_route: $._custom.ingress_route.new('vaultwarden', 'self-hosted', ['websecure'], [
      {
        kind: 'Rule',
        match: std.format('Host(`vaultwarden.%s`) && PathPrefix(`/admin`)', std.extVar('secrets').domain),
        services: [{ name: 'vaultwarden', port: 80, namespace: 'self-hosted' }],
        middlewares: [{ name: 'lan-whitelist', namespace: 'traefik-system' }, { name: 'auth-authelia', namespace: 'traefik-system' }],
      },
      {
        kind: 'Rule',
        match: std.format('Host(`vaultwarden.%s`)', std.extVar('secrets').domain),
        services: [{ name: 'vaultwarden', port: 80, namespace: 'self-hosted' }],
      },
    ], true),
    service: s.new('vaultwarden', { 'app.kubernetes.io/name': 'vaultwarden' }, [
               v1.servicePort.withPort(80) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('http'),
             ])
             + s.metadata.withNamespace('self-hosted')
             + s.metadata.withLabels({ 'app.kubernetes.io/name': 'vaultwarden' }),
    deployment: d.new('vaultwarden',
                      if $.vaultwarden.restore then 0 else 1,
                      [
                        c.new('vaultwarden', $._version.vaultwarden.image)
                        + c.withImagePullPolicy('IfNotPresent')
                        + c.withPorts([
                          v1.containerPort.newNamed(80, 'http'),
                        ])
                        + c.withEnvMap({
                          TZ: $._config.tz,
                          //DISABLE_ADMIN_TOKEN: 'true',
                          DOMAIN: std.format('https://vaultwarden.%s', std.extVar('secrets').domain),
                        })
                        + c.resources.withRequests({ memory: '200M', cpu: '50m' })
                        + c.resources.withLimits({ memory: '200M', cpu: '50m' })
                        + c.securityContext.withAllowPrivilegeEscalation(false)
                        + c.securityContext.withReadOnlyRootFilesystem(true)
                        + c.securityContext.capabilities.withAdd(['NET_BIND_SERVICE'])
                        + c.securityContext.capabilities.withDrop('all')
                        + c.readinessProbe.tcpSocket.withPort('http')
                        + c.readinessProbe.withInitialDelaySeconds(10)
                        + c.readinessProbe.withPeriodSeconds(10)
                        + c.readinessProbe.withTimeoutSeconds(1)
                        + c.livenessProbe.httpGet.withPath('/alive')
                        + c.livenessProbe.httpGet.withPort('http')
                        + c.livenessProbe.withInitialDelaySeconds(30)
                        + c.livenessProbe.withPeriodSeconds(10)
                        + c.livenessProbe.withTimeoutSeconds(3),
                      ],
                      { 'app.kubernetes.io/name': 'vaultwarden' })
                + d.pvcVolumeMount('vaultwarden', '/data', false, {})
                + d.spec.strategy.withType('Recreate')
                + d.metadata.withNamespace('self-hosted')
                + d.spec.template.spec.withTerminationGracePeriodSeconds(5)
                + d.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault')
                + d.spec.template.spec.withAutomountServiceAccountToken(false),
  },
}
