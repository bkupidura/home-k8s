{
  local v1 = $.k.core.v1,
  local p = v1.persistentVolumeClaim,
  local s = v1.service,
  local c = v1.container,
  local d = $.k.apps.v1.deployment,
  cilium+: {
    policy+: {
      'victoria-metrics-single'+: {
        egress+:: [
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'mariadb', 'io.kubernetes.pod.namespace': 'home-infra' } }], toPorts: [{ ports: [{ port: '9104', protocol: 'TCP' }] }] },
        ],
      },
    },
  },
  monitoring+: {
    rules+:: [
      {
        name: 'mariadb',
        rules: [
          {
            alert: 'MysqlWrongBufferPoolUsage',
            expr: 'delta(mysql_global_status_innodb_buffer_pool_reads[5m]) / delta(mysql_global_status_innodb_buffer_pool_read_requests[5m]) > 0.03',
            'for': '60m',
            labels: { service: 'mysql', severity: 'warning' },
            annotations: {
              summary: 'Mysql wrong innodb buffer pool reads, check https://mariadb.com/kb/en/innodb-buffer-pool/#innodb_buffer_pool_size',
            },
          },
          {
            alert: 'MysqlDown',
            expr: 'mysql_up == 0',
            'for': '1m',
            labels: { service: 'mysql', severity: 'critical' },
            annotations: {
              summary: 'Mysql server is down',
            },
          },
          {
            alert: 'MysqlTooManyConnections',
            expr: 'max_over_time(mysql_global_status_threads_connected[5m]) / mysql_global_variables_max_connections > 0.8',
            'for': '5m',
            labels: { service: 'mysql', severity: 'warning' },
            annotations: {
              summary: 'Mysql server is using more than {{ $value | humanizePercentage }} of all available connections',
            },
          },
          {
            alert: 'MysqlSlowQueries',
            expr: 'increase(mysql_global_status_slow_queries[5m]) > 5',
            'for': '10m',
            labels: { service: 'mysql', severity: 'warning' },
            annotations: {
              summary: 'Slow queries observed on Mysql',
            },
          },
          {
            alert: 'MysqlInnodbLogWaits',
            expr: 'rate(mysql_global_status_innodb_log_waits[15m]) > 10',
            'for': '2m',
            labels: { service: 'mysql', severity: 'warning' },
            annotations: {
              summary: 'Mysql InnoDB log waits',
            },
          },
          {
            alert: 'MysqlNoFreePages',
            expr: 'delta(mysql_global_status_innodb_buffer_pool_wait_free[5m]) / 300 > 2',
            'for': '5m',
            labels: { service: 'mysql', severity: 'warning' },
            annotations: {
              summary: 'No free pages in buffer pool',
            },
          },
        ],
      },
    ],
  },
  mariadb: {
    update:: $._config.update,
    restore:: $._config.restore,
    network_policy: $._custom.cilium_network_policy.new(
      'mariadb',
      'home-infra',
      { matchLabels: { 'app.kubernetes.io/name': 'mariadb' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { name: 'mariadb-backup' } },
            { matchLabels: { name: 'mariadb-check' } },
          ],
          toPorts: [
            { ports: [{ port: '3306', protocol: 'TCP' }] },
          ],
        },
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'victoria-metrics-single', 'io.kubernetes.pod.namespace': 'monitoring' } },
          ],
          toPorts: [
            { ports: [{ port: '9104', protocol: 'TCP' }] },
          ],
        },
      ] + std.get($.cilium.policy.mariadb, 'ingress', []),
      egress=[{}],
    ),
    secret: v1.secret.new('mariadb-secrets', {
      MARIADB_ROOT_PASSWORD: std.base64(std.extVar('secrets').mariadb.password),
      'client.cnf': std.base64(std.format(|||
        [client]
        user = root
        password = %s
      |||, std.extVar('secrets').mariadb.password)),
    }) + v1.secret.metadata.withNamespace('home-infra'),
    pvc: p.new('mariadb')
         + p.metadata.withNamespace('home-infra')
         + p.spec.withAccessModes(['ReadWriteOnce'])
         + p.spec.withStorageClassName(std.get($.storage.class_with_encryption.metadata, 'name'))
         + p.spec.resources.withRequests({ storage: '5Gi' }),
    service: s.new('mariadb', { 'app.kubernetes.io/name': 'mariadb' }, [v1.servicePort.withPort(3306) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('mysql')])
             + s.metadata.withNamespace('home-infra')
             + s.metadata.withLabels({ 'app.kubernetes.io/name': 'mariadb' }),
    cronjob_backup: $._custom.cronjob.new('mariadb-backup',
                                          'home-infra',
                                          '30 03,11,19 * * *',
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
                                            c.new('pre-backup', $._version.mariadb.image)
                                            + c.withVolumeMounts([
                                              v1.volumeMount.new('mariadb-data', '/var/lib/mysql', false),
                                              v1.volumeMount.new('mariadb-secrets', '/etc/mysql/conf.d/', true),
                                              v1.volumeMount.new('workdir', '/data', false),
                                            ])
                                            + c.securityContext.withReadOnlyRootFilesystem(true)
                                            + c.withCommand([
                                              '/bin/sh',
                                              '-ec',
                                              std.join('\n', [
                                                'cd /data',
                                                'mariadb-backup --defaults-extra-file=/etc/mysql/conf.d/client.cnf --backup --target-dir=/data --host=mariadb.home-infra',
                                              ]),
                                            ]),
                                          ])
                    + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withHostname('mariadb')
                    + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                      v1.volume.fromSecret('ssh', 'restic-ssh-default') + $.k.core.v1.volume.secret.withDefaultMode(256),
                      v1.volume.fromPersistentVolumeClaim('mariadb-data', 'mariadb'),
                      v1.volume.fromSecret('mariadb-secrets', 'mariadb-secrets'),
                      { name: 'workdir', emptyDir: {} },
                      { name: 'tmp', emptyDir: {} },
                    ])
                    + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.affinity.podAffinity.withRequiredDuringSchedulingIgnoredDuringExecution(
                      v1.podAffinityTerm.withTopologyKey('kubernetes.io/hostname')
                      + v1.podAffinityTerm.labelSelector.withMatchExpressions(
                        { key: 'app.kubernetes.io/name', operator: 'In', values: ['mariadb'] }
                      )
                    ),
    cronjob_restore: $._custom.cronjob.new('mariadb-restore',
                                           'home-infra',
                                           '0 0 * * *',
                                           [
                                             c.new('restore', $._version.mariadb.image)
                                             + c.withVolumeMounts([
                                               v1.volumeMount.new('mariadb-data', '/var/lib/mysql', false),
                                               v1.volumeMount.new('workdir', '/data', false),
                                               v1.volumeMount.new('tmp', '/tmp', false),
                                             ])
                                             + c.securityContext.withReadOnlyRootFilesystem(true)
                                             + c.withCommand([
                                               '/bin/sh',
                                               '-ec',
                                               std.join('\n', [
                                                 'cd /data',
                                                 'mariadb-backup --prepare --target-dir=/data',
                                                 'mariadb-backup --copy-back --target-dir=/data --datadir=/var/lib/mysql/data',
                                                 'chown -R mysql:mysql /var/lib/mysql/data',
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
                                               RESTIC_HOST: 'mariadb',
                                               RESTIC_CACHE_DIR: '/tmp/restic-cache',
                                             })
                                             + c.securityContext.withReadOnlyRootFilesystem(true)
                                             + c.withCommand([
                                               '/bin/sh',
                                               '-ec',
                                               std.join('\n', [
                                                 'cd /data',
                                                 'restic --verbose restore latest --target .',
                                               ]),
                                             ]),
                                           ])
                     + $.k.batch.v1.cronJob.spec.withSuspend(true)
                     + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withHostname('mariadb')
                     + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                       v1.volume.fromSecret('ssh', 'restic-ssh-default') + $.k.core.v1.volume.secret.withDefaultMode(256),
                       v1.volume.fromPersistentVolumeClaim('mariadb-data', 'mariadb'),
                       { name: 'workdir', emptyDir: {} },
                       { name: 'tmp', emptyDir: {} },
                     ]),
    cronjob_check: $._custom.cronjob.new('mariadb-check', 'home-infra', '45 * * * *', [
                     $.k.core.v1.container.new('check', $._version.mariadb.image)
                     + $.k.core.v1.container.withVolumeMounts([
                       v1.volumeMount.new('mariadb-secrets', '/etc/mysql/conf.d/', true),
                     ])
                     + $.k.core.v1.container.withCommand([
                       '/bin/sh',
                       '-ec',
                       std.join('\n', [
                         'mariadb-check --defaults-extra-file=/etc/mysql/conf.d/client.cnf --host=mariadb.home-infra --check --all-databases | grep -i "error" && RC=1 || RC=0; exit $RC',
                       ]),
                     ])
                     + $.k.core.v1.container.securityContext.withReadOnlyRootFilesystem(true),
                   ])
                   + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                     v1.volume.fromSecret('mariadb-secrets', 'mariadb-secrets'),
                   ]),
    init: v1.secret.new('mariadb-init', {
            'init.sql': std.base64(std.strReplace(|||
              CREATE DATABASE homeassistant CHARACTER SET utf8mb4;
              CREATE USER 'homeassistant'@'!!' IDENTIFIED BY '%(homeassistant_password)s';
              GRANT ALL PRIVILEGES ON homeassistant.* TO 'homeassistant'@'!!';
              CREATE DATABASE nextcloud CHARACTER SET utf8mb4;
              CREATE USER 'nextcloud'@'!!' IDENTIFIED BY '%(nextcloud_password)s';
              GRANT ALL PRIVILEGES ON nextcloud.* TO 'nextcloud'@'!!';
              FLUSH PRIVILEGES;
              CREATE DATABASE freshrss CHARACTER SET utf8mb4;
              CREATE USER 'freshrss'@'!!' IDENTIFIED BY '%(freshrss_password)s';
              GRANT ALL PRIVILEGES ON freshrss.* TO 'freshrss'@'!!';
              FLUSH PRIVILEGES;
              CREATE DATABASE authelia CHARACTER SET utf8mb4;
              CREATE USER 'authelia'@'!!' IDENTIFIED BY '%(authelia_password)s';
              GRANT ALL PRIVILEGES ON authelia.* TO 'authelia'@'!!';
              FLUSH PRIVILEGES;
              FLUSH PRIVILEGES;
              CREATE DATABASE paperless CHARACTER SET utf8mb4;
              CREATE USER 'paperless'@'!!' IDENTIFIED BY '%(paperless_password)s';
              GRANT ALL PRIVILEGES ON paperless.* TO 'paperless'@'!!';
              FLUSH PRIVILEGES;
              CREATE DATABASE kitsune CHARACTER SET utf8mb4;
              CREATE USER 'kitsune'@'!!' IDENTIFIED BY '%(kitsune_password)s';
              GRANT ALL PRIVILEGES ON kitsune.* TO 'kitsune'@'!!';
              FLUSH PRIVILEGES;
            ||| % std.extVar('secrets').mariadb.init_script, '!!', '%')),
          })
          + v1.secret.metadata.withNamespace('home-infra'),
    config: v1.configMap.new('mariadb-config', {
              'my.cnf': |||
                [mysqld]
                skip-name-resolve
                explicit_defaults_for_timestamp
                port=3306
                bind-address=0.0.0.0
                datadir=/var/lib/mysql/data
                character-set-server=UTF8
                collation-server=utf8_general_ci

                max_allowed_packet=1M
                key_buffer_size=10M
                max_connections=128
                myisam_recover_options = FORCE
                myisam_sort_buffer_size = 8M
                net_buffer_length = 16K
                read_buffer_size = 256K
                read_rnd_buffer_size = 512K
                sort_buffer_size = 512K
                join_buffer_size = 128K
                table_open_cache = 64
                thread_cache_size = 8
                thread_stack = 192K
                tmp_table_size = 16M

                query_cache_limit = 1M
                query_cache_size = 0M
                query_cache_type = 0

                innodb_buffer_pool_size=128M
                innodb_log_buffer_size = 8M
                innodb_log_file_size = 48M
                max_binlog_size = 96M

                [client]
                port=3306
                default-character-set=UTF8
                [mysqldump]
                max_allowed_packet=16M
                [manager]
                port=3306
              |||,
            })
            + v1.configMap.metadata.withNamespace('home-infra'),
    deployment: d.new('mariadb',
                      if $.mariadb.restore then 0 else 1,
                      [
                        c.new('mariadb', $._version.mariadb.image)
                        + c.withImagePullPolicy('IfNotPresent')
                        + c.withPorts(v1.containerPort.newNamed(3306, 'mysql'))
                        + c.withEnvMap({
                          TZ: $._config.tz,
                          LD_PRELOAD: '/usr/lib/x86_64-linux-gnu/libjemalloc.so.2',
                          MARIADB_AUTO_UPGRADE: '1',
                        })
                        + c.withEnvFrom(v1.envFromSource.secretRef.withName('mariadb-secrets'))
                        + c.withVolumeMounts([
                          v1.volumeMount.new('mariadb-init', '/docker-entrypoint-initdb.d/', true),
                          v1.volumeMount.new('mariadb-config', '/etc/mysql/conf.d/', true),
                          v1.volumeMount.new('mariadb-data', '/var/lib/mysql', false),
                          v1.volumeMount.new('tmp', '/tmp', false),
                          v1.volumeMount.new('run-mysqld', '/run/mysqld', false),
                        ])
                        + c.withVolumeMountsMixin([v1.volumeMount.new('mariadb-secrets', '/secret/client.cnf', true) + v1.volumeMount.withSubPath('client.cnf')])
                        + c.securityContext.withAllowPrivilegeEscalation(false)
                        + c.securityContext.withReadOnlyRootFilesystem(true)
                        + c.securityContext.capabilities.withAdd(['DAC_OVERRIDE', 'SETUID', 'SETGID', 'CHOWN'])
                        + c.securityContext.capabilities.withDrop('all')
                        + (if $.mariadb.update == false then
                             c.resources.withRequests({ cpu: '300m', memory: '768Mi' })
                             + c.resources.withLimits({ cpu: '300m', memory: '768Mi' })
                             + c.readinessProbe.exec.withCommand([
                               '/bin/bash',
                               '-ec',
                               '/usr/bin/mariadb-admin --defaults-extra-file=/secret/client.cnf status',
                             ])
                             + c.readinessProbe.withInitialDelaySeconds(20)
                             + c.readinessProbe.withPeriodSeconds(15)
                             + c.readinessProbe.withTimeoutSeconds(2)
                             + c.livenessProbe.exec.withCommand([
                               '/bin/bash',
                               '-ec',
                               '/usr/bin/mariadb-admin --defaults-extra-file=/secret/client.cnf status',
                             ])
                             + c.livenessProbe.withInitialDelaySeconds(90)
                             + c.livenessProbe.withPeriodSeconds(15)
                             + c.livenessProbe.withTimeoutSeconds(2)
                           else {}),
                        c.new('mariadb-metrics', $._version.mariadb.metrics)
                        + c.withArgs([
                          '--config.my-cnf',
                          '/config/client.cnf',
                          '--collect.global_status',
                          '--collect.global_variables',
                          '--no-collect.info_schema.processlist',
                          '--no-collect.info_schema.innodb_cmp',
                          '--no-collect.info_schema.innodb_cmpmem',
                          '--no-collect.info_schema.query_response_time',
                          '--no-collect.slave_status',
                        ])
                        + c.withImagePullPolicy('IfNotPresent')
                        + c.withPorts(v1.containerPort.newNamed(9104, 'metrics'))
                        + c.withEnvMap({
                          TZ: $._config.tz,
                        })
                        + c.withVolumeMounts([
                          v1.volumeMount.new('mariadb-secrets', '/config/', true),
                        ])
                        + c.securityContext.withAllowPrivilegeEscalation(false)
                        + c.securityContext.withReadOnlyRootFilesystem(true)
                        + c.securityContext.capabilities.withDrop('all')
                        + (if $.mariadb.update == false then
                             c.resources.withRequests({ cpu: '150m', memory: '15Mi' })
                             + c.resources.withLimits({ cpu: '300m', memory: '30Mi' })
                             + c.readinessProbe.httpGet.withPath('/metrics')
                             + c.readinessProbe.httpGet.withPort('metrics')
                             + c.readinessProbe.withInitialDelaySeconds(20)
                             + c.readinessProbe.withPeriodSeconds(10)
                             + c.readinessProbe.withTimeoutSeconds(2)
                             + c.livenessProbe.httpGet.withPath('/metrics')
                             + c.livenessProbe.httpGet.withPort('metrics')
                             + c.livenessProbe.withInitialDelaySeconds(30)
                             + c.livenessProbe.withPeriodSeconds(10)
                             + c.livenessProbe.withTimeoutSeconds(2)
                           else {}),
                      ],
                      { 'app.kubernetes.io/name': 'mariadb' })
                + d.metadata.withAnnotations({ 'reloader.stakater.com/auto': 'true' })
                + d.spec.template.spec.withVolumes([
                  v1.volume.fromSecret('mariadb-init', 'mariadb-init'),
                  v1.volume.fromConfigMap('mariadb-config', 'mariadb-config'),
                  v1.volume.fromSecret('mariadb-secrets', 'mariadb-secrets'),
                  v1.volume.fromPersistentVolumeClaim('mariadb-data', 'mariadb'),
                  v1.volume.fromEmptyDir('tmp', emptyDir={ sizeLimit: '1G' }),
                  v1.volume.fromEmptyDir('run-mysqld', emptyDir={ sizeLimit: '1M' }),
                ])
                + d.spec.strategy.withType('Recreate')
                + d.metadata.withNamespace('home-infra')
                + d.spec.template.spec.withTerminationGracePeriodSeconds(10)
                + d.spec.template.metadata.withAnnotations({
                  'prometheus.io/scrape': 'true',
                  'prometheus.io/port': '9104',
                })
                + d.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault')
                + d.spec.template.spec.withAutomountServiceAccountToken(false),
  },
}
