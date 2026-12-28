{
  local v1 = $.k.core.v1,
  local s = v1.service,
  local p = v1.persistentVolumeClaim,
  local c = v1.container,
  local d = $.k.apps.v1.deployment,
  cilium+: {
    policy+: {
      traefik+: {
        egress+:: [
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'registry', 'io.kubernetes.pod.namespace': 'home-infra' } }], toPorts: [{ ports: [{ port: '5000', protocol: 'TCP' }] }] },
        ],
      },
    },
  },
  registry: {
    restore:: $._config.restore,
    network_policy: $._custom.cilium_network_policy.new(
      'registry',
      'home-infra',
      { matchLabels: { 'app.kubernetes.io/name': 'registry' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'traefik', 'io.kubernetes.pod.namespace': 'traefik-system' } },
          ],
          toPorts: [
            { ports: [{ port: '5000', protocol: 'TCP' }] },
          ],
        },
      ],
      egress=[{}],
    ),
    pvc: p.new('registry')
         + p.metadata.withNamespace('home-infra')
         + p.spec.withAccessModes(['ReadWriteOnce'])
         + p.spec.withStorageClassName(std.get($.storage.class_with_encryption.metadata, 'name'))
         + p.spec.resources.withRequests({ storage: '30Gi' }),
    service: s.new(
               'registry',
               { 'app.kubernetes.io/name': 'registry' },
               [v1.servicePort.withPort(5000) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('http')]
             )
             + s.metadata.withNamespace('home-infra')
             + s.metadata.withLabels({ 'app.kubernetes.io/name': 'registry' }),
    ingress_route: $._custom.ingress_route.new('registry', 'home-infra', ['websecure'], [
      {
        kind: 'Rule',
        match: std.format('Host(`registry.%s`)', std.extVar('secrets').domain),
        services: [{ name: 'registry', port: 5000, namespace: 'home-infra' }],
        middlewares: [{ name: 'lanhypervisor-whitelist', namespace: 'traefik-system' }],
      },
    ], true),
    cronjob_backup: $._custom.cronjob_backup.new('registry', 'home-infra', '15 04 * * *', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose backup .']
    )], 'registry'),
    cronjob_restore: $._custom.cronjob_restore.new('registry', 'home-infra', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose restore latest --target .']
    )], 'registry'),
    cronjob_cleanup: $._custom.cronjob.new('registry-cleanup', 'home-infra', '10 20,12 * * *', [
                       $.k.core.v1.container.new('cleanup', $._version.registry.image)
                       + $.k.core.v1.container.withVolumeMounts([
                         $.k.core.v1.volumeMount.new('registry', '/var/lib/registry', false),
                       ])
                       + $.k.core.v1.container.withCommand([
                         '/bin/sh',
                         '-ec',
                         std.join('\n', ['registry garbage-collect /etc/distribution/config.yml --delete-untagged']),
                       ])
                       + $.k.core.v1.container.securityContext.withReadOnlyRootFilesystem(true),
                     ])
                     + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([$.k.core.v1.volume.fromPersistentVolumeClaim('registry', 'registry')])
                     + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.affinity.podAffinity.withRequiredDuringSchedulingIgnoredDuringExecution(
                       $.k.core.v1.podAffinityTerm.withTopologyKey('kubernetes.io/hostname')
                       + $.k.core.v1.podAffinityTerm.labelSelector.withMatchExpressions(
                         { key: 'app.kubernetes.io/name', operator: 'In', values: ['registry'] }
                       )
                     ),
    secret: v1.secret.new('registry-htpasswd', {
      htpasswd: std.base64(std.extVar('secrets').registry.htpasswd),
    }) + v1.secret.metadata.withNamespace('home-infra'),
    deployment: d.new('registry',
                      1,
                      [
                        c.new('registry', $._version.registry.image)
                        + c.withImagePullPolicy('IfNotPresent')
                        + c.withEnvMap({
                          REGISTRY_STORAGE_DELETE_ENABLED: 'true',
                          REGISTRY_AUTH: 'htpasswd',
                          REGISTRY_AUTH_HTPASSWD_REALM: 'registry',
                          REGISTRY_AUTH_HTPASSWD_PATH: '/auth/htpasswd',
                        })
                        + c.resources.withRequests({ memory: '100M', cpu: '20m' })
                        + c.resources.withLimits({ memory: '200M', cpu: '100m' })
                        + c.withPorts(v1.containerPort.newNamed(5000, 'http'))
                        + c.securityContext.withAllowPrivilegeEscalation(false)
                        + c.securityContext.withReadOnlyRootFilesystem(true)
                        + c.securityContext.capabilities.withDrop('all')
                        + c.livenessProbe.httpGet.withPath('/')
                        + c.livenessProbe.httpGet.withPort('http')
                        + c.livenessProbe.withInitialDelaySeconds(30)
                        + c.livenessProbe.withPeriodSeconds(30)
                        + c.livenessProbe.withTimeoutSeconds(3),
                      ],
                      { 'app.kubernetes.io/name': 'registry' })
                + d.pvcVolumeMount('registry', '/var/lib/registry', false, {})
                + d.secretVolumeMount('registry-htpasswd', '/auth', volumeMountMixin={})
                + d.spec.strategy.withType('Recreate')
                + d.metadata.withNamespace('home-infra')
                + d.spec.template.spec.withTerminationGracePeriodSeconds(5)
                + d.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault')
                + d.spec.template.spec.withAutomountServiceAccountToken(false),
  },
}
