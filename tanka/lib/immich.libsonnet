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
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'immich', 'io.kubernetes.pod.namespace': 'self-hosted' } }], toPorts: [{ ports: [{ port: '2283', protocol: 'TCP' }] }] },
        ],
        ingress+:: [
          { fromEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'immich', 'io.kubernetes.pod.namespace': 'self-hosted' } }], toPorts: [{ ports: [{ port: '8443', protocol: 'TCP' }] }] },
        ],
      },
      valkey+: {
        ingress+:: [
          { fromEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'immich', 'io.kubernetes.pod.namespace': 'self-hosted' } }], toPorts: [{ ports: [{ port: '6379', protocol: 'TCP' }] }] },
        ],
      },
      'victoria-metrics-single'+: {
        egress+:: [
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'immich', 'io.kubernetes.pod.namespace': 'self-hosted' } }], toPorts: [{ ports: [{ port: '8081', protocol: 'TCP' }, { port: '8082', protocol: 'TCP' }] }] },
        ],
      },
    },
  },
  falco+: {
    exception+:: {
      immich: {
        // immich-postgres healthcheck.sh calls pg_isready
        'immich-postgres-pg-isready-sensitive-file-exception.yaml': std.manifestYamlDoc([
          {
            rule: 'Read sensitive file untrusted',
            condition: std.format('and not (proc.name=pg_isready and container.image.repository=registry.%s/immich-postgres)', std.extVar('secrets').domain),
            override: {
              condition: 'append',
            },
          },
        ]),
        // immich-postgres entrypoint chmods socket to set sgid
        'incubating-immich-postgres-socket-chmod-exception.yaml': std.manifestYamlDoc([
          {
            macro: 'user_known_set_setuid_or_setgid_bit_conditions',
            condition: std.format('or (container.image.repository=registry.%s/immich-postgres and proc.name=chmod and proc.cmdline="chmod 03775 /var/run/postgresql")', std.extVar('secrets').domain),
            override: {
              condition: 'append',
            },
          },
        ]),
      },
    },
  },
  monitoring+: {
    extra_scrape+:: {
      immich: {
        job_name: 'immich',
        metrics_path: '/metrics',
        scheme: 'http',
        scrape_interval: '10s',
        static_configs: [
          { targets: ['immich.self-hosted:8081', 'immich.self-hosted:8082'] },
        ],
      },
    },
  },
  immich: {
    update:: $._config.update,
    restore:: $._config.restore,
    network_policy: $._custom.cilium_network_policy.new(
      'immich',
      'self-hosted',
      { matchLabels: { 'app.kubernetes.io/name': 'immich' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'traefik', 'io.kubernetes.pod.namespace': 'traefik-system' } },
          ],
          toPorts: [
            { ports: [{ port: '2283', protocol: 'TCP' }] },
          ],
        },
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '8081', protocol: 'TCP' }, { port: '8082', protocol: 'TCP' }] },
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
            { matchLabels: { 'app.kubernetes.io/name': 'immich-postgres', 'io.kubernetes.pod.namespace': 'self-hosted' } },
          ],
          toPorts: [
            { ports: [{ port: '5432', protocol: 'TCP' }] },
          ],
        },
        {
          toEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'valkey', 'io.kubernetes.pod.namespace': 'home-infra' } },
          ],
          toPorts: [
            { ports: [{ port: '6379', protocol: 'TCP' }] },
          ],
        },
        {
          toCIDRSet: [
            { cidr: std.format('%s/32', $._config.vip.ingress) },
          ],
          toPorts: [
            { ports: [{ port: '443', protocol: 'TCP' }] },
          ],
        },
      ],
    ),
    network_policy_postgres: $._custom.cilium_network_policy.new(
      'immich-postgres',
      'self-hosted',
      { matchLabels: { 'app.kubernetes.io/name': 'immich-postgres' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'immich' } },
            { matchLabels: { name: 'immich-postgres-backup' } },
            { matchLabels: { name: 'immich-postgres-restore' } },
          ],
          toPorts: [
            { ports: [{ port: '5432', protocol: 'TCP' }] },
          ],
        },
      ],
      egress=[{}],
    ),
    pvc_immich: p.new('immich-data')
                + p.metadata.withNamespace('self-hosted')
                + p.spec.withAccessModes(['ReadWriteOnce'])
                + p.spec.withStorageClassName(std.get($.storage.class_with_encryption.metadata, 'name'))
                + p.spec.resources.withRequests({ storage: '70Gi' }),
    pvc_postgres: p.new('immich-postgres')
                  + p.metadata.withNamespace('self-hosted')
                  + p.spec.withAccessModes(['ReadWriteOnce'])
                  + p.spec.withStorageClassName(std.get($.storage.class_with_encryption.metadata, 'name'))
                  + p.spec.resources.withRequests({ storage: '1Gi' }),
    ingress_route: $._custom.ingress_route.new('photos', 'self-hosted', ['websecure'], [
      {
        kind: 'Rule',
        match: std.format('Host(`photos.%s`)', std.extVar('secrets').domain),
        services: [{ name: 'immich', port: 2283 }],
        middlewares: [{ name: 'lan-whitelist', namespace: 'traefik-system' }],
      },
    ], true),
    service_immich: s.new('immich', { 'app.kubernetes.io/name': 'immich' }, [
                      v1.servicePort.withPort(2283) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('http'),
                      v1.servicePort.withPort(8081) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('api-metrics'),
                      v1.servicePort.withPort(8082) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('ms-metrics'),
                    ])
                    + s.metadata.withLabels({ 'app.kubernetes.io/name': 'immich' })
                    + s.metadata.withNamespace('self-hosted'),
    service_postgres: s.new('immich-postgres', { 'app.kubernetes.io/name': 'immich-postgres' }, [v1.servicePort.withPort(5432) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('postgres')])
                      + s.metadata.withNamespace('self-hosted')
                      + s.metadata.withLabels({ 'app.kubernetes.io/name': 'immich-postgres' }),
    secret: v1.secret.new('immich-secrets', {
      DB_PASSWORD: std.base64(std.extVar('secrets').immich.postgres.password),
      REDIS_PASSWORD: std.base64(std.extVar('secrets').immich.valkey.password),
    }) + v1.secret.metadata.withNamespace('self-hosted'),
    secret_postgres: v1.secret.new('immich-postgres-secrets', {
      POSTGRES_PASSWORD: std.base64(std.extVar('secrets').immich.postgres.password),
      PGPASSWORD: std.base64(std.extVar('secrets').immich.postgres.password),
    }) + v1.secret.metadata.withNamespace('self-hosted'),
    config_postgres: v1.configMap.new('immich-postgres-config', {
                       'postgresql.override.conf': |||
                         listen_addresses = '*'
                         max_wal_size = 512MB
                         shared_buffers = 128MB
                       |||,
                     })
                     + v1.configMap.metadata.withNamespace('self-hosted'),
    cronjob_backup_postgres: $._custom.cronjob.new('immich-postgres-backup',
                                                   'self-hosted',
                                                   '55 04,20 * * *',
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
                                                     c.new('pre-backup', $._version.immich.postgres)
                                                     + c.withVolumeMounts([
                                                       v1.volumeMount.new('workdir', '/data', false),
                                                     ])
                                                     + c.securityContext.withReadOnlyRootFilesystem(true)
                                                     + c.withEnvFrom([v1.envFromSource.secretRef.withName('immich-postgres-secrets')])
                                                     + c.withCommand([
                                                       '/bin/sh',
                                                       '-ec',
                                                       std.join('\n', [
                                                         'cd /data',
                                                         'pg_dumpall -U postgres -h immich-postgres.self-hosted -f db-backup-$(date +%d-%m-%YT%H:%M:%S).sql',
                                                       ]),
                                                     ]),
                                                   ])
                             + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withHostname('immich-postgres')
                             + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                               v1.volume.fromSecret('ssh', 'restic-ssh-default') + $.k.core.v1.volume.secret.withDefaultMode(256),
                               { name: 'workdir', emptyDir: {} },
                               { name: 'tmp', emptyDir: {} },
                             ]),
    cronjob_restore_postgres: $._custom.cronjob.new('immich-postgres-restore',
                                                    'self-hosted',
                                                    '0 0 * * *',
                                                    [
                                                      c.new('restore', $._version.immich.postgres)
                                                      + c.withVolumeMounts([
                                                        v1.volumeMount.new('workdir', '/data', false),
                                                      ])
                                                      + c.securityContext.withReadOnlyRootFilesystem(true)
                                                      + c.withEnvFrom([v1.envFromSource.secretRef.withName('immich-postgres-secrets')])
                                                      + c.withCommand([
                                                        '/bin/sh',
                                                        '-ec',
                                                        std.join('\n', [
                                                          'cd /data',
                                                          'LATEST=`find . -type f -printf "%T+ %p\n" | sort -r | head  -1 | cut -f2 -d" "`',
                                                          'echo using $LATEST backup',
                                                          'psql -U postgres -h immich-postgres.self-hosted -f $LATEST',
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
                                                        RESTIC_HOST: 'immich-postgres',
                                                        RESTIC_CACHE_DIR: '/tmp/restic-cache',
                                                      })
                                                      + c.securityContext.withReadOnlyRootFilesystem(true)
                                                      + c.withCommand([
                                                        '/bin/sh',
                                                        '-ec',
                                                        std.join('\n', [
                                                          'cd /data',
                                                          'restic --verbose restore latest -H immich-postgres --target .',
                                                        ]),
                                                      ]),
                                                    ])
                              + $.k.batch.v1.cronJob.spec.withSuspend(true)
                              + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withHostname('immich-postgres')
                              + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                                v1.volume.fromSecret('ssh', 'restic-ssh-default') + $.k.core.v1.volume.secret.withDefaultMode(256),
                                { name: 'workdir', emptyDir: {} },
                                { name: 'tmp', emptyDir: {} },
                              ]),
    cronjob_backup_immich: $._custom.cronjob_backup.new('immich', 'self-hosted', '00 05,21 * * *', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose backup .']
    )], 'immich-data'),
    cronjob_restore_immich: $._custom.cronjob_restore.new('immich', 'self-hosted', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose restore latest --target .']
    )], 'immich-data'),
    deployment_immich: d.new('immich',
                             if $.immich.restore then 0 else 1,
                             [
                               c.new('immich', $._version.immich.image)
                               + c.withImagePullPolicy('IfNotPresent')
                               + c.withPorts([v1.containerPort.newNamed(2283, 'http'), v1.containerPort.newNamed(8081, 'api-metrics'), v1.containerPort.newNamed(8082, 'ms-metrics')])
                               + c.withEnvMap({
                                 TZ: $._config.tz,
                                 DB_HOSTNAME: 'immich-postgres.self-hosted',
                                 DB_PORT: '5432',
                                 DB_DATABASE_NAME: 'immich',
                                 DB_USERNAME: 'postgres',
                                 DB_VECTOR_EXTENSION: 'vectorchord',
                                 REDIS_HOSTNAME: 'valkey.home-infra',
                                 REDIS_USERNAME: 'immich',
                                 IMMICH_TELEMETRY_INCLUDE: 'all',
                                 IMMICH_PORT: '2283',
                                 IMMICH_HOST: '0.0.0.0',
                                 VIPS_CONCURRENCY: '2',
                               })
                               + c.withEnvFrom([v1.envFromSource.secretRef.withName('immich-secrets')])
                               + c.securityContext.withAllowPrivilegeEscalation(false)
                               + c.securityContext.withReadOnlyRootFilesystem(true)
                               + c.securityContext.capabilities.withDrop('all')
                               + (
                                 if $.immich.update == false then
                                   c.resources.withRequests({ cpu: '250m', memory: '700M' })
                                   + c.resources.withLimits({ cpu: '400m', memory: '1800M', 'devic.es/video-dri': 1 })
                                   + c.livenessProbe.httpGet.withPath('/api/server/ping')
                                   + c.livenessProbe.httpGet.withPort('http')
                                   + c.livenessProbe.withInitialDelaySeconds(90)
                                   + c.livenessProbe.withPeriodSeconds(10)
                                   + c.livenessProbe.withTimeoutSeconds(2)
                                   + c.readinessProbe.httpGet.withPath('/api/server/ping')
                                   + c.readinessProbe.httpGet.withPort('http')
                                   + c.readinessProbe.withInitialDelaySeconds(30)
                                   + c.readinessProbe.withPeriodSeconds(10)
                                   + c.readinessProbe.withTimeoutSeconds(2)
                                 else
                                   c.resources.withLimits({ 'devic.es/video-dri': 1 })
                               ),
                             ],
                             { 'app.kubernetes.io/name': 'immich' })
                       + d.metadata.withAnnotations({ 'reloader.stakater.com/auto': 'true' })
                       + d.spec.template.spec.withNodeSelector({ video_processing: 'true' })
                       + d.pvcVolumeMount('immich-data', '/usr/src/app/upload', false, {})
                       + d.spec.strategy.withType('Recreate')
                       + d.metadata.withNamespace('self-hosted')
                       + d.spec.template.spec.withTerminationGracePeriodSeconds(10)
                       + d.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault')
                       + d.spec.template.spec.withAutomountServiceAccountToken(false),
    deployment_postgres: d.new('immich-postgres',
                               1,
                               [
                                 c.new('postgres', $._version.immich.postgres)
                                 + c.withImagePullPolicy('IfNotPresent')
                                 + c.withPorts(v1.containerPort.newNamed(5432, 'postgres'))
                                 + c.withEnvMap({
                                   TZ: $._config.tz,
                                   POSTGRES_INITDB_ARGS: '--data-checksums',
                                   POSTGRES_USER: 'postgres',
                                   POSTGRES_DB: 'immich',
                                   PGDATA: '/var/lib/postgresql/data/pgdata',
                                 })
                                 + c.withEnvFrom([v1.envFromSource.secretRef.withName('immich-postgres-secrets')])
                                 + c.withVolumeMounts([
                                   v1.volumeMount.new('etc-postgresql', '/etc/postgresql', false),
                                   v1.volumeMount.new('immich-postgres', '/var/lib/postgresql/data', false),
                                   v1.volumeMount.new('var-run-postgresql', '/var/run/postgresql', false),
                                 ])
                                 + c.securityContext.withAllowPrivilegeEscalation(false)
                                 + c.securityContext.withReadOnlyRootFilesystem(true)
                                 + c.securityContext.capabilities.withAdd(['DAC_OVERRIDE', 'FOWNER', 'SETUID', 'SETGID', 'CHOWN'])
                                 + c.securityContext.capabilities.withDrop('all')
                                 + (if $.immich.update == false then
                                      c.resources.withRequests({ cpu: '300m', memory: '200M' })
                                      + c.resources.withLimits({ cpu: '600m', memory: '400M' })
                                      + c.readinessProbe.exec.withCommand(['/usr/local/bin/healthcheck.sh'])
                                      + c.readinessProbe.withInitialDelaySeconds(20)
                                      + c.readinessProbe.withPeriodSeconds(15)
                                      + c.readinessProbe.withTimeoutSeconds(3)
                                      + c.livenessProbe.exec.withCommand(['/usr/local/bin/healthcheck.sh'])
                                      + c.livenessProbe.withInitialDelaySeconds(60)
                                      + c.livenessProbe.withPeriodSeconds(15)
                                      + c.livenessProbe.withTimeoutSeconds(5)
                                    else {}),
                               ],
                               { 'app.kubernetes.io/name': 'immich-postgres' })
                         + d.metadata.withAnnotations({ 'reloader.stakater.com/auto': 'true' })
                         + d.spec.template.spec.withInitContainers([
                           c.new('init-pg-config', $._version.ubuntu.image)
                           + c.withCommand(['/bin/sh', '-c'])
                           + c.withArgs(['cp /config/postgresql.override.conf /etc/postgresql/postgresql.override.conf'])
                           + c.securityContext.withAllowPrivilegeEscalation(false)
                           + c.securityContext.withReadOnlyRootFilesystem(true)
                           + c.securityContext.capabilities.withDrop('all')
                           + c.withVolumeMounts([
                             v1.volumeMount.new('etc-postgresql', '/etc/postgresql', false),
                             v1.volumeMount.new('immich-postgres-config', '/config', true),
                           ]),
                         ])
                         + d.spec.template.spec.withVolumes([
                           v1.volume.fromConfigMap('immich-postgres-config', 'immich-postgres-config'),
                           v1.volume.fromPersistentVolumeClaim('immich-postgres', 'immich-postgres'),
                           v1.volume.fromEmptyDir('etc-postgresql', emptyDir={ sizeLimit: '1M' }),
                           v1.volume.fromEmptyDir('var-run-postgresql', emptyDir={ sizeLimit: '1M' }),
                         ])
                         + d.spec.strategy.withType('Recreate')
                         + d.metadata.withNamespace('self-hosted')
                         + d.spec.template.spec.withTerminationGracePeriodSeconds(20)
                         + d.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault')
                         + d.spec.template.spec.withAutomountServiceAccountToken(false),
  },
}
