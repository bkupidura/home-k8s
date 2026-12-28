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
          { toEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'zigbee2mqtt', 'io.kubernetes.pod.namespace': 'smart-home' } }], toPorts: [{ ports: [{ port: '8080', protocol: 'TCP' }] }] },
        ],
      },
      'broker-ha'+: {
        ingress+:: [
          { fromEndpoints: [{ matchLabels: { 'app.kubernetes.io/name': 'zigbee2mqtt', 'io.kubernetes.pod.namespace': 'smart-home' } }], toPorts: [{ ports: [{ port: '1883', protocol: 'TCP' }] }] },
        ],
      },
    },
  },
  authelia+: {
    access_control+:: [
      {
        order: 1,
        rule: {
          domain: [
            std.format('z2m.%s', std.extVar('secrets').domain),
          ],
          subject: 'group:smart-home-infra',
          policy: 'one_factor',
        },
      },
    ],
  },
  zigbee2mqtt: {
    restore:: $._config.restore,
    network_policy: $._custom.cilium_network_policy.new(
      'zigbee2mqtt',
      'smart-home',
      { matchLabels: { 'app.kubernetes.io/name': 'zigbee2mqtt' } },
      ingress=[
        {
          fromEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'traefik', 'io.kubernetes.pod.namespace': 'traefik-system' } },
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
          toEndpoints: [
            { matchLabels: { 'app.kubernetes.io/name': 'broker-ha', 'io.kubernetes.pod.namespace': 'home-infra' } },
          ],
          toPorts: [
            { ports: [{ port: '1883', protocol: 'TCP' }] },
          ],
        },
      ],
    ),
    pvc: p.new('zigbee2mqtt')
         + p.metadata.withNamespace('smart-home')
         + p.spec.withAccessModes(['ReadWriteOnce'])
         + p.spec.withStorageClassName(std.get($.storage.class_with_encryption.metadata, 'name'))
         + p.spec.resources.withRequests({ storage: '128Mi' }),
    ingress_route: $._custom.ingress_route.new('zigbee2mqtt', 'smart-home', ['websecure'], [
      {
        kind: 'Rule',
        match: std.format('Host(`z2m.%s`)', std.extVar('secrets').domain),
        services: [{ name: 'zigbee2mqtt', port: 8080, namespace: 'smart-home' }],
        middlewares: [{ name: 'lan-whitelist', namespace: 'traefik-system' }, { name: 'auth-authelia', namespace: 'traefik-system' }],
      },
    ], true),
    cronjob_backup: $._custom.cronjob_backup.new('zigbee2mqtt', 'smart-home', '00 04 * * *', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose backup .']
    )], 'zigbee2mqtt'),
    cronjob_restore: $._custom.cronjob_restore.new('zigbee2mqtt', 'smart-home', 'restic-secrets-default', 'restic-ssh-default', ['/bin/sh', '-ec', std.join(
      '\n',
      ['cd /data', 'restic --verbose restore latest --target .']
    )], 'zigbee2mqtt'),
    cronjob_zigbee_firmware_upgrade: $._custom.cronjob.new('zigbee-firmware-upgrade', 'smart-home', '0 0 * * *', [
                                       c.new('upgrade', $._version.zigbee2mqtt.deconz)
                                       + c.withImagePullPolicy('IfNotPresent')
                                       + c.withWorkingDir('/work')
                                       + c.withVolumeMounts([
                                         v1.volumeMount.new('work', '/work', false),
                                       ])
                                       + c.withCommand([
                                         '/bin/sh',
                                         '-ec',
                                         std.join('\n', [
                                           std.format('curl "https://deconz.dresden-elektronik.de/deconz-firmware/%s" -o %s', [$._version.zigbee2mqtt.firmware, $._version.zigbee2mqtt.firmware]),
                                           std.format('curl "https://deconz.dresden-elektronik.de/deconz-firmware/%s.md5" -o %s.md5', [$._version.zigbee2mqtt.firmware, $._version.zigbee2mqtt.firmware]),
                                           std.format('md5sum -c %s.md5 || exit', $._version.zigbee2mqtt.firmware),
                                           std.format('/usr/bin/GCFFlasher_internal -f %s -d /dev/ttyACM0', $._version.zigbee2mqtt.firmware),
                                         ]),
                                       ])
                                       + c.resources.withLimits({ 'devic.es/zigbee': 1 })
                                       + c.securityContext.withReadOnlyRootFilesystem(true),
                                     ])
                                     + $.k.batch.v1.cronJob.spec.withSuspend(true)
                                     + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                                       { name: 'work', emptyDir: {} },
                                     ])
                                     + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.affinity.podAntiAffinity.withRequiredDuringSchedulingIgnoredDuringExecution(
                                       v1.podAffinityTerm.withTopologyKey('kubernetes.io/hostname')
                                       + v1.podAffinityTerm.labelSelector.withMatchExpressions(
                                         { key: 'app.kubernetes.io/name', operator: 'In', values: ['zigbee2mqtt'] }
                                       )
                                     )
                                     + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.affinity.nodeAffinity.requiredDuringSchedulingIgnoredDuringExecution.withNodeSelectorTerms(
                                       { matchExpressions: [{ key: 'zigbee_controller', operator: 'In', values: ['true'] }] },
                                     ),
    service: s.new('zigbee2mqtt', { 'app.kubernetes.io/name': 'zigbee2mqtt' }, [v1.servicePort.withPort(8080) + v1.servicePort.withProtocol('TCP') + v1.servicePort.withName('http')])
             + s.metadata.withNamespace('smart-home')
             + s.metadata.withLabels({ 'app.kubernetes.io/name': 'zigbee2mqtt' }),
    deployment: d.new('zigbee2mqtt',
                      if $.zigbee2mqtt.restore then 0 else 1,
                      [
                        c.new('zigbee2mqtt', $._version.zigbee2mqtt.image)
                        + c.withImagePullPolicy('IfNotPresent')
                        + c.withPorts(v1.containerPort.newNamed(8080, 'http'))
                        + c.withEnvMap({
                          TZ: $._config.tz,
                          ZIGBEE2MQTT_DATA: '/app/data',
                        })
                        + c.resources.withRequests({ memory: '150Mi', cpu: '50m' })
                        + c.resources.withLimits({ memory: '150Mi', cpu: '50m', 'devic.es/zigbee': 1 })
                        + c.securityContext.withAllowPrivilegeEscalation(false)
                        + c.securityContext.withReadOnlyRootFilesystem(true)
                        + c.securityContext.capabilities.withDrop('all')
                        + c.readinessProbe.tcpSocket.withPort('http')
                        + c.readinessProbe.withInitialDelaySeconds(30)
                        + c.readinessProbe.withPeriodSeconds(10)
                        + c.readinessProbe.withTimeoutSeconds(1)
                        + c.livenessProbe.httpGet.withPath('/')
                        + c.livenessProbe.httpGet.withPort('http')
                        + c.livenessProbe.withInitialDelaySeconds(180)
                        + c.livenessProbe.withPeriodSeconds(10)
                        + c.livenessProbe.withTimeoutSeconds(3),
                      ],
                      { 'app.kubernetes.io/name': 'zigbee2mqtt' })
                + d.pvcVolumeMount('zigbee2mqtt', '/app/data', false, {})
                + d.spec.strategy.withType('Recreate')
                + d.spec.template.spec.withNodeSelector({ zigbee_controller: 'true' })
                + d.metadata.withNamespace('smart-home')
                + d.spec.template.spec.withTerminationGracePeriodSeconds(60)
                + d.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault')
                + d.spec.template.spec.withAutomountServiceAccountToken(false),
  },
}
