{
  k: import 'github.com/jsonnet-libs/k8s-libsonnet/1.35/main.libsonnet',
  _custom:: {
    helm: {
      valuesSecret(name, values): $.k.core.v1.secret.new(name, {
        'values.yaml': std.base64(std.manifestYamlDoc(values, true)),
      }) + $.k.core.v1.secret.metadata.withNamespace('kube-system'),
      new(name, chart_name, repo, version, targetNamespace, values={}, valuesSecretObj=null): {
        local secretName = if valuesSecretObj != null then valuesSecretObj.metadata.name else null,
        apiVersion: 'helm.cattle.io/v1',
        kind: 'HelmChart',
        metadata: {
          name: name,
          namespace: 'kube-system',
          [if valuesSecretObj != null then 'annotations']: {
            'checksum/values-secret': std.md5(std.manifestJson(valuesSecretObj)),
          },
        },
        spec: {
          repo: repo,
          chart: chart_name,
          version: version,
          targetNamespace: targetNamespace,
          [if secretName == null then 'valuesContent']: std.manifestYamlDoc(values, true),
          [if secretName != null then 'valuesSecrets']: [{ name: secretName, keys: ['values.yaml'] }],
        },
      },
    },
    cronjob: {
      new(name, namespace, schedule, containers, initContainers=[]): $.k.batch.v1.cronJob.new(name, schedule, containers)
                                                                     + $.k.batch.v1.cronJob.metadata.withNamespace(namespace)
                                                                     + $.k.batch.v1.cronJob.spec.withSuccessfulJobsHistoryLimit(1)
                                                                     + $.k.batch.v1.cronJob.spec.withConcurrencyPolicy('Forbid')
                                                                     + (if std.length(initContainers) > 0 then $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withInitContainers(initContainers) else {})
                                                                     + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withRestartPolicy('OnFailure')
                                                                     + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.securityContext.seccompProfile.withType('RuntimeDefault'),
    },
    cronjob_backup: {
      new(name, namespace, schedule, password_secret, ssh_secret, command, pvc): $._custom.cronjob.new(name + '-backup', namespace, schedule, [
                                                                                   $.k.core.v1.container.new('backup', $._version.restic.image)
                                                                                   + $.k.core.v1.container.withVolumeMounts([
                                                                                     $.k.core.v1.volumeMount.new('data', '/data', false),
                                                                                     if ssh_secret != null then $.k.core.v1.volumeMount.new('ssh', '/root/.ssh', false),
                                                                                     $.k.core.v1.volumeMount.new('tmp', '/tmp', false),
                                                                                   ])
                                                                                   + $.k.core.v1.container.withEnvFrom($.k.core.v1.envFromSource.secretRef.withName(password_secret))
                                                                                   + $.k.core.v1.container.withEnvMap({
                                                                                     RESTIC_CACHE_DIR: '/tmp/restic-cache',
                                                                                   })
                                                                                   + $.k.core.v1.container.securityContext.withReadOnlyRootFilesystem(true)
                                                                                   + $.k.core.v1.container.withCommand(command),
                                                                                 ])
                                                                                 + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withHostname(name)
                                                                                 + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                                                                                   $.k.core.v1.volume.fromPersistentVolumeClaim('data', pvc),
                                                                                   if ssh_secret != null then $.k.core.v1.volume.fromSecret('ssh', ssh_secret) + $.k.core.v1.volume.secret.withDefaultMode(256),
                                                                                   { name: 'tmp', emptyDir: {} },
                                                                                 ])
                                                                                 + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.affinity.podAffinity.withRequiredDuringSchedulingIgnoredDuringExecution(
                                                                                   $.k.core.v1.podAffinityTerm.withTopologyKey('kubernetes.io/hostname')
                                                                                   + $.k.core.v1.podAffinityTerm.labelSelector.withMatchExpressions(
                                                                                     { key: 'app.kubernetes.io/name', operator: 'In', values: [name] }
                                                                                   )
                                                                                 ),
    },
    cronjob_restore: {
      new(name, namespace, password_secret, ssh_secret, command, pvc): $._custom.cronjob.new(name + '-restore', namespace, '0 0 * * *', [
                                                                         $.k.core.v1.container.new('restore', $._version.restic.image)
                                                                         + $.k.core.v1.container.withVolumeMounts([
                                                                           $.k.core.v1.volumeMount.new('data', '/data', false),
                                                                           if ssh_secret != null then $.k.core.v1.volumeMount.new('ssh', '/root/.ssh', false),
                                                                           $.k.core.v1.volumeMount.new('tmp', '/tmp', false),
                                                                         ])
                                                                         + $.k.core.v1.container.withEnvFrom($.k.core.v1.envFromSource.secretRef.withName(password_secret))
                                                                         + $.k.core.v1.container.withEnvMap({
                                                                           RESTIC_HOST: name,
                                                                           RESTIC_CACHE_DIR: '/tmp/restic-cache',
                                                                         })
                                                                         + $.k.core.v1.container.securityContext.withReadOnlyRootFilesystem(true)
                                                                         + $.k.core.v1.container.withCommand(command),
                                                                       ])
                                                                       + $.k.batch.v1.cronJob.spec.withSuspend(true)
                                                                       + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withHostname(name)
                                                                       + $.k.batch.v1.cronJob.spec.jobTemplate.spec.template.spec.withVolumes([
                                                                         $.k.core.v1.volume.fromPersistentVolumeClaim('data', pvc),
                                                                         if ssh_secret != null then $.k.core.v1.volume.fromSecret('ssh', ssh_secret) + $.k.core.v1.volume.secret.withDefaultMode(256),
                                                                         { name: 'tmp', emptyDir: {} },
                                                                       ]),
    },
    ingress_route: {
      new(name, namespace, entrypoints, routes, tls): {
        apiVersion: 'traefik.io/v1alpha1',
        kind: 'IngressRoute',
        metadata: {
          name: name,
          namespace: namespace,
        },
        spec: {
          entryPoints: entrypoints,
          routes: routes,
          [if tls != null then 'tls']: if tls == true then {} else {
            secretName: tls,
          },

        },
      },
    },
    traefik_middleware: {
      new(name, spec): {
        apiVersion: 'traefik.io/v1alpha1',
        kind: 'Middleware',
        metadata: {
          name: name,
          namespace: 'traefik-system',
        },
        spec: spec,
      },
    },
    cilium_network_policy: {
      new(name, namespace, endpointSelector, ingress=null, egress=null, ingressDeny=null, egressDeny=null): {
        apiVersion: 'cilium.io/v2',
        kind: 'CiliumNetworkPolicy',
        metadata: {
          name: name,
          namespace: namespace,
        },
        spec: {
          endpointSelector: endpointSelector,
          [if ingress != null then 'ingress']: ingress,
          [if egress != null then 'egress']: egress,
          [if ingressDeny != null then 'ingressDeny']: ingressDeny,
          [if egressDeny != null then 'egressDeny']: egressDeny,
        },
      },
    },
  },
}
