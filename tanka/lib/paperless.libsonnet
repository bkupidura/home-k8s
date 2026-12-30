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
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'paperless', 'io.kubernetes.pod.namespace': 'self-hosted' } }], toPorts: [{ ports: [{ port: '8000', protocol: 'TCP' }] }] },
        ],
      },
      valkey+: {
        ingress+:: [
          { fromEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'paperless', 'io.kubernetes.pod.namespace': 'self-hosted' } }], toPorts: [{ ports: [{ port: '6379', protocol: 'TCP' }] }] },
        ],
      },
      mariadb+: {
        ingress+:: [
          { fromEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'paperless', 'io.kubernetes.pod.namespace': 'self-hosted' } }], toPorts: [{ ports: [{ port: '3306', protocol: 'TCP' }] }] },
        ],
      },
    },
  },
  falco+: {
    exception+:: {
      paperless: {
        // s6 init drops root to paperless for manage.py and services
        'incubating-paperless-s6-setuid-exception.yaml': std.manifestYamlDoc([
          {
            macro: 'user_known_non_sudo_setuid_conditions',
            condition: std.format('or (container.image.repository=registry.%s/paperless-ngx and evt.arg.uid=paperless and proc.name=s6-applyuidgid)', std.extVar('secrets').domain),
            override: {
              condition: 'append',
            },
          },
        ]),
      },
    },
  },
  authelia+: {
    access_control+:: [
      {
        order: 1,
        rule: {
          domain: [
            std.format('paperless.%s', std.extVar('secrets').domain),
          ],
          subject: 'group:docs',
          policy: 'two_factor',
        },
      },
    ],
  },
  paperless: {
    update:: $._config.update,
    restore:: $._config.restore,
    network_policy: $._custom.cilium_network_policy.new(
      'paperless',
      'self-hosted',
      { matchLabels: { 'app.kubernetes.io/name': 'paperless' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'traefik', 'io.kubernetes.pod.namespace': 'traefik-system' } },
          ],
          toPorts: [
            { ports: [{ port: '8000', protocol: 'TCP' }] },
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
            { matchLabels: { 'app.kubernetes.io/name': 'mariadb', 'io.kubernetes.pod.namespace': 'home-infra' } },
          ],
          toPorts: [
            { ports: [{ port: '3306', protocol: 'TCP' }] },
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
            { cidr: '0.0.0.0/0', except: $._config.cilium_network_local },
          ],
          toPorts: [
            { ports: [{ port: '993', protocol: 'TCP' }] },
          ],
        },
        {
          toCIDRSet: [
            { cidr: '0.0.0.0/0', except: $._config.cilium_network_local },
          ],
          toPorts: [
            { ports: [{ port: '443', protocol: 'TCP' }, { port: '80', protocol: 'TCP' }] },
          ],
        },
      ],
    ),
    pvc: p.new('paperless')
         + p.metadata.withNamespace('self-hosted')
         + p.spec.withAccessModes(['ReadWriteOnce'])
         + p.spec.withStorageClassName(std.get($.storage.class_with_encryption.metadata, 'name'))
         + p.spec.resources.withRequests({ storage: '2Gi' }),
    service: s.new('paperless', { 'app.kubernetes.io/name': 'paperless' }, [v1.servicePort.withPort(8000) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('http')])
             + s.metadata.withNamespace('self-hosted')
             + s.metadata.withLabels({ 'app.kubernetes.io/name': 'paperless' }),
    ingress_route: $._custom.ingress_route.new('paperless', 'self-hosted', ['websecure'], [
      {
        kind: 'Rule',
        match: std.format('Host(`paperless.%s`)', std.extVar('secrets').domain),
        services: [{ name: 'paperless', port: 8000 }],
        middlewares: [{ name: 'lan-whitelist', namespace: 'traefik-system' }, { name: 'auth-authelia', namespace: 'traefik-system' }],
      },
    ], true),
    cronjob_backup: $._custom.cronjob_backup.new('paperless', 'self-hosted', '10 03,11,19 * * *', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose backup .']
    )], 'paperless'),
    cronjob_restore: $._custom.cronjob_restore.new('paperless', 'self-hosted', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose restore latest --target .']
    )], 'paperless'),
    secret: v1.secret.new('paperless-secrets', {
      PAPERLESS_DBPASS: std.base64(std.extVar('secrets').paperless.db.password),
      PAPERLESS_REDIS: std.base64(std.extVar('secrets').paperless.redis_url),
      PAPERLESS_SECRET_KEY: std.base64(std.extVar('secrets').paperless.secret_key),
    }) + v1.secret.metadata.withNamespace('self-hosted'),
    deployment: d.new('paperless',
                      if $.paperless.restore then 0 else 1,
                      [
                        c.new('paperless', $._version.paperless.image)
                        + c.withImagePullPolicy('IfNotPresent')
                        + c.withPorts([
                          v1.containerPort.newNamed(8000, 'http'),
                        ])
                        + c.withEnvMap({
                          PAPERLESS_DBENGINE: 'mariadb',
                          PAPERLESS_DBHOST: 'mariadb.home-infra',
                          PAPERLESS_DBPORT: '3306',
                          PAPERLESS_DBNAME: 'paperless',
                          PAPERLESS_DBUSER: 'paperless',
                          PAPERLESS_URL: std.format('https://paperless.%s', std.extVar('secrets').domain),
                          PAPERLESS_ALLOWED_HOSTS: std.format('paperless.%s', std.extVar('secrets').domain),
                          PAPERLESS_OCR_LANGUAGE: 'pol+eng',
                          PAPERLESS_FILENAME_FORMAT: '{{ document_type }}/{{ created_year }}/{{ created_month }}/{{ title }}',
                          PAPERLESS_CONSUMPTION_DIR: '/data/consume',
                          PAPERLESS_DATA_DIR: '/data/data',
                          PAPERLESS_EMPTY_TRASH_DIR: '/data/trash',
                          PAPERLESS_MEDIA_ROOT: '/data/media',
                          PAPERLESS_REDIS_PREFIX: 'paperless',
                          PAPERLESS_ENABLE_HTTP_REMOTE_USER: 'true',
                          PAPERLESS_ENABLE_HTTP_REMOTE_USER_API: 'true',
                          PAPERLESS_HTTP_REMOTE_USER_HEADER_NAME: 'HTTP_REMOTE_USER',
                          PAPERLESS_LOGOUT_REDIRECT_URL: std.format('https://auth.%s', std.extVar('secrets').domain),
                          PAPERLESS_USE_X_FORWARD_HOST: 'True',
                          PAPERLESS_OCR_USER_ARGS: '{"invalidate_digital_signatures": true}',
                          PAPERLESS_TASK_WORKERS: '1',
                          PAPERLESS_THREADS_PER_WORKER: '1',
                          PAPERLESS_EMAIL_TASK_CRON: '*/10 * * * *',
                          PAPERLESS_CONVERT_MEMORY_LIMIT: '100',
                          S6_READ_ONLY_ROOT: '1',
                        })
                        + c.withEnvFrom(v1.envFromSource.secretRef.withName('paperless-secrets'))
                        + c.resources.withRequests({ memory: '700M', cpu: '400m' })
                        + c.resources.withLimits({ memory: '2000M', cpu: '500m' })
                        + c.securityContext.withAllowPrivilegeEscalation(false)
                        + c.securityContext.withReadOnlyRootFilesystem(true)
                        + c.securityContext.capabilities.withAdd(['CHOWN', 'SETUID', 'SETGID', 'DAC_OVERRIDE'])
                        + c.securityContext.capabilities.withDrop('all')
                        + (if $.paperless.update == false then
                             c.readinessProbe.tcpSocket.withPort('http')
                             + c.readinessProbe.withInitialDelaySeconds(10)
                             + c.readinessProbe.withPeriodSeconds(10)
                             + c.readinessProbe.withTimeoutSeconds(1)
                             + c.livenessProbe.httpGet.withPath('/')
                             + c.livenessProbe.httpGet.withPort('http')
                             + c.livenessProbe.httpGet.withHttpHeaders([{ name: 'Host', value: std.format('paperless.%s', std.extVar('secrets').domain) }])
                             + c.livenessProbe.withInitialDelaySeconds(300)
                             + c.livenessProbe.withPeriodSeconds(10)
                             + c.livenessProbe.withTimeoutSeconds(3)
                           else {}),
                      ],
                      { 'app.kubernetes.io/name': 'paperless' })
                + d.pvcVolumeMount('paperless', '/data', false, {})
                + d.emptyVolumeMount('run', '/run', volumeMixin=v1.volume.emptyDir.withSizeLimit('10M'))
                + d.emptyVolumeMount('tmp', '/tmp', volumeMixin=v1.volume.emptyDir.withSizeLimit('2G'))
                + d.spec.strategy.withType('Recreate')
                + d.metadata.withNamespace('self-hosted')
                + d.spec.template.spec.withTerminationGracePeriodSeconds(3)
                + d.spec.template.spec.withEnableServiceLinks(false)
                + d.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault')
                + d.spec.template.spec.withAutomountServiceAccountToken(false),
  },
}
