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
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'unifi', 'io.kubernetes.pod.namespace': 'home-infra' } }], toPorts: [{ ports: [{ port: '8443', protocol: 'TCP' }, { port: '80', protocol: 'TCP' }] }] },
        ],
      },
    },
  },
  falco+: {
    exception+:: {
      unifi: {
        // mongo docker-entrypoint.sh runs `dpkg --print-architecture`
        'incubating-unifi-mongo-dpkg-arch-check-exception.yaml': std.manifestYamlDoc([
          {
            macro: 'user_known_package_manager_in_container',
            condition: std.format('or (container.image.repository=registry.%s/mongo and proc.cmdline="dpkg --print-architecture")', std.extVar('secrets').domain),
            override: {
              condition: 'append',
            },
          },
        ]),
        // mongo image sets GLIBC_TUNABLES=glibc.pthread.rseq=0 for tcmalloc
        'incubating-unifi-mongo-glibc-tunables-exception.yaml': std.manifestYamlDoc([
          {
            rule: 'Potential Local Privilege Escalation via Environment Variables Misuse',
            condition: std.format('and not (container.image.repository=registry.%s/mongo and proc.env[GLIBC_TUNABLES]="glibc.pthread.rseq=0")', std.extVar('secrets').domain),
            override: {
              condition: 'append',
            },
          },
        ]),
      },
    },
  },
  unifi: {
    restore:: $._config.restore,
    network_policy: $._custom.cilium_network_policy.new(
      'unifi',
      'home-infra',
      { matchLabels: { 'app.kubernetes.io/name': 'unifi' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'traefik', 'io.kubernetes.pod.namespace': 'traefik-system' } },
          ],
          toPorts: [
            { ports: [{ port: '80', protocol: 'TCP' }, { port: '8443', protocol: 'TCP' }] },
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
            { matchLabels: { 'app.kubernetes.io/name': 'unifi-mongo', 'io.kubernetes.pod.namespace': 'home-infra' } },
          ],
          toPorts: [
            { ports: [{ port: '27017', protocol: 'TCP' }] },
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
      ],
    ),
    network_policy_mongo: $._custom.cilium_network_policy.new(
      'unifi-mongo',
      'home-infra',
      { matchLabels: { 'app.kubernetes.io/name': 'unifi-mongo' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'unifi' } },
            { matchLabels: { name: 'unifi-mongo-backup' } },
            { matchLabels: { name: 'unifi-mongo-restore' } },
          ],
          toPorts: [
            { ports: [{ port: '27017', protocol: 'TCP' }] },
          ],
        },
      ],
      egress=[{}],
    ),
    pvc: p.new('unifi')
         + p.metadata.withNamespace('home-infra')
         + p.spec.withAccessModes(['ReadWriteOnce'])
         + p.spec.withStorageClassName(std.get($.storage.class_with_encryption.metadata, 'name'))
         + p.spec.resources.withRequests({ storage: '4Gi' }),
    pvc_mongo: p.new('unifi-mongo')
               + p.metadata.withNamespace('home-infra')
               + p.spec.withAccessModes(['ReadWriteOnce'])
               + p.spec.withStorageClassName(std.get($.storage.class_with_encryption.metadata, 'name'))
               + p.spec.resources.withRequests({ storage: '4Gi' }),
    ingress_route_https: $._custom.ingress_route.new('unifi', 'home-infra', ['websecure'], [
      {
        kind: 'Rule',
        match: std.format('Host(`unifi.%s`)', std.extVar('secrets').domain),
        services: [{ name: 'unifi', port: 8443, namespace: 'home-infra', scheme: 'https' }],
        middlewares: [{ name: 'lanmgmt-whitelist', namespace: 'traefik-system' }, { name: 'x-forwarded-proto-https', namespace: 'traefik-system' }],
      },
    ], true),
    ingress_route_http: $._custom.ingress_route.new('unifi-http', 'home-infra', ['web'], [
      {
        kind: 'Rule',
        match: std.format('Host(`unifi.%s`)', std.extVar('secrets').domain),
        services: [{ name: 'unifi', port: 80, namespace: 'home-infra', scheme: 'http' }],
        middlewares: [{ name: 'lanmgmt-whitelist', namespace: 'traefik-system' }],
      },
    ], null),
    secret_mongo: v1.secret.new('unifi-mongo-secrets', {
      MONGO_INITDB_ROOT_PASSWORD: std.base64(std.extVar('secrets').unifi.mongo.root_password),
      'config.yaml': std.base64(std.manifestYamlDoc({ password: std.extVar('secrets').unifi.mongo.root_password })),
    }) + v1.secret.metadata.withNamespace('home-infra'),
    secret_mongo_init: v1.secret.new('unifi-mongo-init', {
      'init.js': std.base64(std.format(|||
        db.getSiblingDB('admin').createUser({
          user: 'unifi',
          pwd: %s,
          roles: [
            'clusterMonitor',
            { db: 'unifi', role: 'dbOwner' },
            { db: 'unifi_stat', role: 'dbOwner' },
            { db: 'unifi_audit', role: 'dbOwner' },
            { db: 'unifi_restore', role: 'dbOwner' },
          ],
        });
      |||, std.escapeStringJson(std.extVar('secrets').unifi.mongo.password))),
    }) + v1.secret.metadata.withNamespace('home-infra'),
    cronjob_backup: $._custom.cronjob_backup.new('unifi', 'home-infra', '15 04 * * *', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose backup .']
    )], 'unifi'),
    cronjob_restore: $._custom.cronjob_restore.new('unifi', 'home-infra', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose restore latest --target .']
    )], 'unifi'),
    cronjob_backup_mongo: $._custom.cronjob.new('unifi-mongo-backup',
                                                'home-infra',
                                                '10 04 * * *',
                                                [
                                                  c.new('backup', $._version.restic.image)
                                                  + c.withVolumeMounts([
                                                    v1.volumeMount.new('ssh', '/root/.ssh', false),
                                                    v1.volumeMount.new('workdir', '/data', false),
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
                                                  c.new('pre-backup', $._version.unifi.mongo)
                                                  + c.withVolumeMounts([
                                                    v1.volumeMount.new('workdir', '/data', false),
                                                    v1.volumeMount.new('unifi-mongo-secrets', '/etc/mongo-tools', true),
                                                  ])
                                                  + c.securityContext.withReadOnlyRootFilesystem(true)
                                                  + c.withCommand([
                                                    '/bin/sh',
                                                    '-ec',
                                                    std.join('\n', [
                                                      'cd /data',
                                                      'mongodump --config=/etc/mongo-tools/config.yaml --host=unifi-mongo.home-infra --username=root --authenticationDatabase=admin --archive=unifi-mongo.archive',
                                                    ]),
                                                  ]),
                                                ])
                          + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withHostname('unifi-mongo')
                          + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                            v1.volume.fromSecret('ssh', 'restic-ssh-default') + $.k.core.v1.volume.secret.withDefaultMode(256),
                            v1.volume.fromSecret('unifi-mongo-secrets', 'unifi-mongo-secrets'),
                            { name: 'workdir', emptyDir: {} },
                            { name: 'tmp', emptyDir: {} },
                          ]),
    cronjob_restore_mongo: $._custom.cronjob.new('unifi-mongo-restore',
                                                 'home-infra',
                                                 '0 0 * * *',
                                                 [
                                                   c.new('restore', $._version.unifi.mongo)
                                                   + c.withVolumeMounts([
                                                     v1.volumeMount.new('workdir', '/data', false),
                                                     v1.volumeMount.new('unifi-mongo-secrets', '/etc/mongo-tools', true),
                                                   ])
                                                   + c.securityContext.withReadOnlyRootFilesystem(true)
                                                   + c.withCommand([
                                                     '/bin/sh',
                                                     '-ec',
                                                     std.join('\n', [
                                                       'cd /data',
                                                       "mongorestore --config=/etc/mongo-tools/config.yaml --host=unifi-mongo.home-infra --username=root --authenticationDatabase=admin --archive=unifi-mongo.archive --drop --nsInclude='unifi*'",
                                                     ]),
                                                   ]),
                                                 ],
                                                 [
                                                   c.new('pre-restore', $._version.restic.image)
                                                   + c.withVolumeMounts([
                                                     v1.volumeMount.new('ssh', '/root/.ssh', false),
                                                     v1.volumeMount.new('workdir', '/data', false),
                                                     v1.volumeMount.new('tmp', '/tmp', false),
                                                   ])
                                                   + c.withEnvFrom(v1.envFromSource.secretRef.withName('restic-secrets-default'))
                                                   + c.withEnvMap({
                                                     RESTIC_HOST: 'unifi-mongo',
                                                     RESTIC_CACHE_DIR: '/tmp/restic-cache',
                                                   })
                                                   + c.securityContext.withReadOnlyRootFilesystem(true)
                                                   + c.withCommand([
                                                     '/bin/sh',
                                                     '-ec',
                                                     std.join('\n', [
                                                       'cd /data',
                                                       'restic --verbose restore latest -H unifi-mongo --target .',
                                                     ]),
                                                   ]),
                                                 ])
                           + $.k.batch.v1.cronJob.spec.withSuspend(true)
                           + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withHostname('unifi-mongo')
                           + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                             v1.volume.fromSecret('ssh', 'restic-ssh-default') + $.k.core.v1.volume.secret.withDefaultMode(256),
                             v1.volume.fromSecret('unifi-mongo-secrets', 'unifi-mongo-secrets'),
                             { name: 'workdir', emptyDir: {} },
                             { name: 'tmp', emptyDir: {} },
                           ]),
    service: s.new('unifi', { 'app.kubernetes.io/name': 'unifi' }, [
               v1.servicePort.withPort(80) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('http'),
               v1.servicePort.withPort(8443) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('https'),
             ])
             + s.metadata.withNamespace('home-infra')
             + s.metadata.withLabels({ 'app.kubernetes.io/name': 'unifi' }),
    service_mongo: s.new('unifi-mongo', { 'app.kubernetes.io/name': 'unifi-mongo' }, [
                     v1.servicePort.withPort(27017) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('mongo'),
                   ])
                   + s.metadata.withNamespace('home-infra')
                   + s.metadata.withLabels({ 'app.kubernetes.io/name': 'unifi-mongo' }),
    deployment: d.new('unifi',
                      if $.unifi.restore then 0 else 1,
                      [
                        c.new('unifi', $._version.unifi.image)
                        + c.withImagePullPolicy('IfNotPresent')
                        + c.withPorts([
                          v1.containerPort.newNamed(80, 'http'),
                          v1.containerPort.newNamed(8443, 'https'),
                        ])
                        + c.withEnvMap({
                          TZ: $._config.tz,
                          MEM_LIMIT: '384',
                        })
                        + c.withVolumeMounts([
                          v1.volumeMount.new('unifi', '/config', false),
                          v1.volumeMount.new('unifi', '/usr/lib/unifi/data', false) + v1.volumeMount.withSubPath('data'),
                          v1.volumeMount.new('unifi', '/usr/lib/unifi/logs', false) + v1.volumeMount.withSubPath('logs'),
                          v1.volumeMount.new('unifi-run', '/usr/lib/unifi/run', false),
                          v1.volumeMount.new('run', '/run', false),
                          v1.volumeMount.new('tmp', '/tmp', false),
                        ])
                        + c.resources.withRequests({ memory: '384Mi', cpu: '100m' })
                        + c.resources.withLimits({ memory: '768Mi', cpu: '300m' })
                        + c.securityContext.withAllowPrivilegeEscalation(false)
                        + c.securityContext.withReadOnlyRootFilesystem(true)
                        + c.securityContext.capabilities.withAdd(['SETUID', 'SETGID', 'CHOWN', 'DAC_OVERRIDE'])
                        + c.securityContext.capabilities.withDrop('all')
                        + c.readinessProbe.tcpSocket.withPort('https')
                        + c.readinessProbe.withInitialDelaySeconds(30)
                        + c.readinessProbe.withPeriodSeconds(10)
                        + c.readinessProbe.withTimeoutSeconds(1)
                        + c.livenessProbe.tcpSocket.withPort('https')
                        + c.livenessProbe.withInitialDelaySeconds(120)
                        + c.livenessProbe.withPeriodSeconds(10)
                        + c.livenessProbe.withTimeoutSeconds(1)
                        + c.livenessProbe.withFailureThreshold(6),
                      ],
                      { 'app.kubernetes.io/name': 'unifi' })
                + d.spec.template.spec.withVolumes([
                  v1.volume.fromPersistentVolumeClaim('unifi', 'unifi'),
                  v1.volume.fromEmptyDir('unifi-run', emptyDir={ sizeLimit: '1M' }),
                  v1.volume.fromEmptyDir('run', emptyDir={ sizeLimit: '20M' }),
                  v1.volume.fromEmptyDir('tmp', emptyDir={ sizeLimit: '100M' }),
                ])
                + d.spec.strategy.withType('Recreate')
                + d.metadata.withNamespace('home-infra')
                + d.spec.template.spec.withTerminationGracePeriodSeconds(30)
                + d.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault')
                + d.spec.template.spec.withAutomountServiceAccountToken(false),
    deployment_mongo: d.new('unifi-mongo',
                            1,
                            [
                              c.new('mongo', $._version.unifi.mongo)
                              + c.withImagePullPolicy('IfNotPresent')
                              + c.withPorts([v1.containerPort.newNamed(27017, 'mongo')])
                              + c.withArgs(['--wiredTigerEngineConfigString', 'cache_size=128M'])
                              + c.withEnvMap({
                                TZ: $._config.tz,
                                MONGO_INITDB_ROOT_USERNAME: 'root',
                              })
                              + c.withEnvFrom([v1.envFromSource.secretRef.withName('unifi-mongo-secrets')])
                              + c.withVolumeMounts([
                                v1.volumeMount.new('unifi-mongo-init', '/docker-entrypoint-initdb.d/', true),
                                v1.volumeMount.new('unifi-mongo', '/data/db', false),
                                v1.volumeMount.new('tmp', '/tmp', false),
                              ])
                              + c.resources.withRequests({ memory: '128Mi', cpu: '50m' })
                              + c.resources.withLimits({ memory: '320Mi', cpu: '150m' })
                              + c.securityContext.withAllowPrivilegeEscalation(false)
                              + c.securityContext.withReadOnlyRootFilesystem(true)
                              + c.securityContext.withRunAsNonRoot(true)
                              + c.securityContext.withRunAsUser(999)
                              + c.securityContext.withRunAsGroup(999)
                              + c.securityContext.capabilities.withDrop('all')
                              + c.readinessProbe.tcpSocket.withPort('mongo')
                              + c.readinessProbe.withInitialDelaySeconds(10)
                              + c.readinessProbe.withPeriodSeconds(10)
                              + c.readinessProbe.withTimeoutSeconds(1)
                              + c.livenessProbe.tcpSocket.withPort('mongo')
                              + c.livenessProbe.withInitialDelaySeconds(60)
                              + c.livenessProbe.withPeriodSeconds(10)
                              + c.livenessProbe.withTimeoutSeconds(1),
                            ],
                            { 'app.kubernetes.io/name': 'unifi-mongo' })
                      + d.spec.template.spec.withVolumes([
                        v1.volume.fromSecret('unifi-mongo-init', 'unifi-mongo-init'),
                        v1.volume.fromPersistentVolumeClaim('unifi-mongo', 'unifi-mongo'),
                        v1.volume.fromEmptyDir('tmp', emptyDir={ sizeLimit: '50M' }),
                      ])
                      + d.spec.template.spec.securityContext.withFsGroup(999)
                      + d.spec.strategy.withType('Recreate')
                      + d.metadata.withNamespace('home-infra')
                      + d.spec.template.spec.withTerminationGracePeriodSeconds(30)
                      + d.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault')
                      + d.spec.template.spec.withAutomountServiceAccountToken(false),
  },
}
