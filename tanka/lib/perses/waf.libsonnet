{
  kind: 'Dashboard',
  metadata: {
    name: 'waf',
    createdAt: '2026-11-22T10:58:37.385432508Z',
    updatedAt: '2026-11-22T10:58:48.681301428Z',
    version: 1,
    project: 'home-lab',
  },
  spec: {
    display: {
      name: 'WAF',
    },
    panels: {
      '0_0': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Detected requests by reason',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'right',
                size: 'medium',
                values: [
                  'sum',
                ],
              },
              visual: {
                areaOpacity: 0.3,
                connectNulls: false,
                display: 'bar',
                lineWidth: 1,
              },
              yAxis: {
                format: {
                  shortValues: true,
                  unit: 'decimal',
                },
                label: '',
                show: true,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'VictoriaLogsTimeSeriesQuery',
                  spec: {
                    query: "kubernetes__container_name: \"waf\" parsed__logger: \"http.handlers.waf\" Coraza | extract '[msg \"<reason>\"]' from parsed__msg | stats by (reason) count() as log_count",
                  },
                },
              },
            },
          ],
        },
      },
      '0_1': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Detected requests by client/server',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'bottom',
                values: [
                  'sum',
                ],
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'bar',
                lineWidth: 1,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'VictoriaLogsTimeSeriesQuery',
                  spec: {
                    query: 'kubernetes__container_name: "waf" parsed__logger: "http.log.access" parsed__status:403 | stats by (parsed__request.client_ip, parsed__request.host) count() as log_count',
                  },
                },
              },
            },
          ],
        },
      },
      '0_2': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Geo-blocked requests by client/host',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'bottom',
                values: [
                  'sum',
                ],
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'bar',
                lineWidth: 1,
              },
              yAxis: {
                format: {
                  shortValues: true,
                  unit: 'decimal',
                },
                label: '',
                show: true,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'VictoriaLogsTimeSeriesQuery',
                  spec: {
                    query: 'kubernetes__container_name: "waf" parsed__logger: "http.log.access" parsed__block_reason:"geo-country" | stats by (parsed__request.client_ip, parsed__request.host) count() as log_count',
                  },
                },
              },
            },
          ],
        },
      },
      '1_0': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Number of 1XX requests',
          },
          plugin: {
            kind: 'StatChart',
            spec: {
              calculation: 'last-number',
              colorMode: 'value',
              sparkline: {},
              thresholds: {
                steps: [
                  {
                    color: '#73bf69',
                    value: 0,
                  },
                  {
                    color: '#f2495c',
                    value: 80,
                  },
                ],
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'PrometheusTimeSeriesQuery',
                  spec: {
                    query: 'sum(increase(caddy_http_request_duration_seconds_count{server="waf", code=~"1.."}[1m]))',
                  },
                },
              },
            },
          ],
        },
      },
      '1_1': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Number of 2XX requests',
          },
          plugin: {
            kind: 'StatChart',
            spec: {
              calculation: 'last-number',
              colorMode: 'value',
              sparkline: {},
              thresholds: {
                steps: [
                  {
                    color: '#73bf69',
                    value: 0,
                  },
                  {
                    color: '#f2495c',
                    value: 80,
                  },
                ],
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'PrometheusTimeSeriesQuery',
                  spec: {
                    query: 'sum(increase(caddy_http_request_duration_seconds_count{server="waf", code=~"2.."}[1m]))',
                  },
                },
              },
            },
          ],
        },
      },
      '1_10': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Avg 5XX requests',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'right',
                values: [
                  'last-number',
                  'max',
                ],
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'line',
                lineWidth: 1,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'PrometheusTimeSeriesQuery',
                  spec: {
                    query: 'sum by (host) (rate(caddy_http_request_duration_seconds_count{server="waf", host!="_other", code=~"5.."}[5m]))',
                    seriesNameFormat: '{{ host }}',
                  },
                },
              },
            },
          ],
        },
      },
      '1_2': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Number of 3XX requests',
          },
          plugin: {
            kind: 'StatChart',
            spec: {
              calculation: 'last-number',
              colorMode: 'value',
              sparkline: {},
              thresholds: {
                steps: [
                  {
                    color: '#73bf69',
                    value: 0,
                  },
                  {
                    color: '#f2495c',
                    value: 80,
                  },
                ],
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'PrometheusTimeSeriesQuery',
                  spec: {
                    query: 'sum(increase(caddy_http_request_duration_seconds_count{server="waf", code=~"3.."}[1m]))',
                  },
                },
              },
            },
          ],
        },
      },
      '1_3': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Number of 4XX requests',
          },
          plugin: {
            kind: 'StatChart',
            spec: {
              calculation: 'last-number',
              colorMode: 'value',
              sparkline: {},
              thresholds: {
                steps: [
                  {
                    color: '#73bf69',
                    value: 0,
                  },
                  {
                    color: '#f2495c',
                    value: 80,
                  },
                ],
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'PrometheusTimeSeriesQuery',
                  spec: {
                    query: 'sum(increase(caddy_http_request_duration_seconds_count{server="waf", code=~"4.."}[1m]))',
                  },
                },
              },
            },
          ],
        },
      },
      '1_4': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Number of 5XX requests',
          },
          plugin: {
            kind: 'StatChart',
            spec: {
              calculation: 'last-number',
              colorMode: 'value',
              sparkline: {},
              thresholds: {
                steps: [
                  {
                    color: '#73bf69',
                    value: 0,
                  },
                  {
                    color: '#f2495c',
                    value: 80,
                  },
                ],
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'PrometheusTimeSeriesQuery',
                  spec: {
                    query: 'sum(increase(caddy_http_request_duration_seconds_count{server="waf", code=~"5.."}[1m]))',
                  },
                },
              },
            },
          ],
        },
      },
      '1_5': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Requests per host',
          },
          plugin: {
            kind: 'PieChart',
            spec: {
              calculation: 'last-number',
              legend: {
                position: 'bottom',
              },
              radius: 50,
              showLabels: false,
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'PrometheusTimeSeriesQuery',
                  spec: {
                    query: 'sum by (host) (rate(caddy_http_request_duration_seconds_count{server="waf", host!="_other"}[5m]))',
                    seriesNameFormat: '{{ host }}',
                  },
                },
              },
            },
          ],
        },
      },
      '1_6': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Requests per status code',
          },
          plugin: {
            kind: 'PieChart',
            spec: {
              calculation: 'last-number',
              legend: {
                mode: 'table',
                position: 'right',
              },
              radius: 50,
              showLabels: false,
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'PrometheusTimeSeriesQuery',
                  spec: {
                    query: 'sum by (code) (rate(caddy_http_request_duration_seconds_count{server="waf", host!="_other"}[5m]))',
                    seriesNameFormat: '{{ code }}',
                  },
                },
              },
            },
          ],
        },
      },
      '1_7': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Avg number of requests',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'right',
                values: [
                  'last-number',
                  'max',
                ],
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'line',
                lineWidth: 1,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'PrometheusTimeSeriesQuery',
                  spec: {
                    query: 'sum by (host) (rate(caddy_http_request_duration_seconds_count{server="waf"}[5m]))',
                    seriesNameFormat: '{{ host }}',
                  },
                },
              },
            },
          ],
        },
      },
      '1_8': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Avg number of requests',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'right',
                values: [
                  'last-number',
                  'max',
                ],
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'line',
                lineWidth: 1,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'PrometheusTimeSeriesQuery',
                  spec: {
                    query: 'sum by (code) (rate(caddy_http_request_duration_seconds_count{server="waf", host!="_other"}[5m]))',
                    seriesNameFormat: '{{ code }}',
                  },
                },
              },
            },
          ],
        },
      },
      '1_9': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Avg 4XX requests',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'right',
                values: [
                  'last',
                  'max',
                ],
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'line',
                lineWidth: 1,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'PrometheusTimeSeriesQuery',
                  spec: {
                    query: 'sum by (host) (rate(caddy_http_request_duration_seconds_count{server="waf", host!="_other", code=~"4.."}[5m]))',
                    seriesNameFormat: '{{ host }}',
                  },
                },
              },
            },
          ],
        },
      },
      '2_1': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Requests per remote address 4XX/5XX ($host)',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'right',
                values: [
                  'sum',
                ],
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'bar',
                lineWidth: 1,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'VictoriaLogsTimeSeriesQuery',
                  spec: {
                    query: 'kubernetes__container_name: "waf" parsed__logger: "http.log.access" | parsed__request.host: $host | parsed__status:~"^[45].." | stats by (parsed__request.remote_ip, parsed__request.client_ip) count() as log_count',
                  },
                },
              },
            },
          ],
        },
      },
      '2_2': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Requests per remote address ($host)',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'right',
                values: [
                  'sum',
                ],
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'bar',
                lineWidth: 1,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'VictoriaLogsTimeSeriesQuery',
                  spec: {
                    query: 'kubernetes__container_name: "waf" parsed__logger: "http.log.access" | parsed__request.host: $host | stats by (parsed__request.remote_ip, parsed__request.client_ip) count() as log_count',
                  },
                },
              },
            },
          ],
        },
      },
      '2_3': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Requests per response code ($host)',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'right',
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'bar',
                lineWidth: 1,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'VictoriaLogsTimeSeriesQuery',
                  spec: {
                    query: 'kubernetes__container_name: "waf" parsed__logger: "http.log.access" | parsed__request.host: $host | stats by (parsed__status) count() as log_count',
                  },
                },
              },
            },
          ],
        },
      },
      '2_4': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Requests per method ($host)',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'list',
                position: 'bottom',
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'bar',
                lineWidth: 1,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'VictoriaLogsTimeSeriesQuery',
                  spec: {
                    query: 'kubernetes__container_name: "waf" parsed__logger: "http.log.access" | parsed__request.host: $host | stats by (parsed__request.method) count() as log_count',
                  },
                },
              },
            },
          ],
        },
      },
      '2_5': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Requests per path ($host)',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'bottom',
                values: [
                  'sum',
                ],
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'bar',
                lineWidth: 1,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'VictoriaLogsTimeSeriesQuery',
                  spec: {
                    query: 'kubernetes__container_name: "waf" parsed__logger: "http.log.access" | parsed__request.host: $host | stats by (parsed__request.uri) count() as log_count',
                  },
                },
              },
            },
          ],
        },
      },
      '413f01c99e7d4a838df2482cb79174b9': {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Request per blocked reason ($host)',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'right',
                values: [
                  'sum',
                ],
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'bar',
                lineStyle: 'solid',
                lineWidth: 1.25,
                pointRadius: 2.75,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'VictoriaLogsTimeSeriesQuery',
                  spec: {
                    query: "kubernetes__container_name:\"waf\" parsed__logger:\"http.handlers.waf\" Coraza | extract '[unique_id \"<uid>\"]' from parsed__msg | extract '[msg \"<reason>\"]' from parsed__msg | filter uid:in (kubernetes__container_name:\"waf\" \"WAF rule violation detected\" parsed__hostname:=\"$host\" | fields parsed__unique_id) | stats by (reason) count() as log_count",
                  },
                },
              },
            },
          ],
        },
      },
      c6c892dbbf854db4ac56f249f70e7185: {
        kind: 'Panel',
        spec: {
          display: {
            name: 'Blocked requests by reason',
          },
          plugin: {
            kind: 'TimeSeriesChart',
            spec: {
              legend: {
                mode: 'table',
                position: 'right',
                values: [
                  'sum',
                ],
              },
              visual: {
                areaOpacity: 0,
                connectNulls: false,
                display: 'bar',
                lineStyle: 'solid',
                lineWidth: 1.25,
                pointRadius: 2.75,
              },
            },
          },
          queries: [
            {
              kind: 'TimeSeriesQuery',
              spec: {
                plugin: {
                  kind: 'VictoriaLogsTimeSeriesQuery',
                  spec: {
                    query: "kubernetes__container_name:\"waf\" parsed__logger:\"http.handlers.waf\" Coraza NOT \"949110\" | extract '[unique_id \"<uid>\"]' from parsed__msg | extract '[msg \"<reason>\"]' from parsed__msg | filter uid:in (kubernetes__container_name:\"waf\" parsed__logger:\"http.handlers.waf\" \"WAF rule violation detected\" | fields parsed__unique_id) | stats by (reason) count() as log_count",
                  },
                },
              },
            },
          ],
        },
      },
    },
    layouts: [
      {
        kind: 'Grid',
        spec: {
          display: {
            title: 'WAF',
            collapse: {
              open: true,
            },
          },
          items: [
            {
              x: 0,
              y: 9,
              width: 24,
              height: 11,
              content: {
                '$ref': '#/spec/panels/0_0',
              },
            },
            {
              x: 0,
              y: 20,
              width: 12,
              height: 12,
              content: {
                '$ref': '#/spec/panels/0_1',
              },
            },
            {
              x: 12,
              y: 20,
              width: 12,
              height: 12,
              content: {
                '$ref': '#/spec/panels/0_2',
              },
            },
            {
              x: 0,
              y: 0,
              width: 24,
              height: 9,
              content: {
                '$ref': '#/spec/panels/c6c892dbbf854db4ac56f249f70e7185',
              },
            },
          ],
        },
      },
      {
        kind: 'Grid',
        spec: {
          display: {
            title: 'Requests',
            collapse: {
              open: true,
            },
          },
          items: [
            {
              x: 0,
              y: 0,
              width: 4,
              height: 7,
              content: {
                '$ref': '#/spec/panels/1_0',
              },
            },
            {
              x: 4,
              y: 0,
              width: 5,
              height: 7,
              content: {
                '$ref': '#/spec/panels/1_1',
              },
            },
            {
              x: 9,
              y: 0,
              width: 5,
              height: 7,
              content: {
                '$ref': '#/spec/panels/1_2',
              },
            },
            {
              x: 14,
              y: 0,
              width: 5,
              height: 7,
              content: {
                '$ref': '#/spec/panels/1_3',
              },
            },
            {
              x: 19,
              y: 0,
              width: 5,
              height: 7,
              content: {
                '$ref': '#/spec/panels/1_4',
              },
            },
            {
              x: 0,
              y: 7,
              width: 12,
              height: 8,
              content: {
                '$ref': '#/spec/panels/1_5',
              },
            },
            {
              x: 12,
              y: 7,
              width: 12,
              height: 8,
              content: {
                '$ref': '#/spec/panels/1_6',
              },
            },
            {
              x: 0,
              y: 15,
              width: 24,
              height: 7,
              content: {
                '$ref': '#/spec/panels/1_7',
              },
            },
            {
              x: 0,
              y: 22,
              width: 24,
              height: 8,
              content: {
                '$ref': '#/spec/panels/1_8',
              },
            },
            {
              x: 0,
              y: 30,
              width: 12,
              height: 8,
              content: {
                '$ref': '#/spec/panels/1_9',
              },
            },
            {
              x: 12,
              y: 30,
              width: 12,
              height: 8,
              content: {
                '$ref': '#/spec/panels/1_10',
              },
            },
          ],
        },
      },
      {
        kind: 'Grid',
        spec: {
          display: {
            title: 'Per host',
            collapse: {
              open: true,
            },
          },
          items: [
            {
              x: 0,
              y: 15,
              width: 24,
              height: 9,
              content: {
                '$ref': '#/spec/panels/2_1',
              },
            },
            {
              x: 0,
              y: 7,
              width: 24,
              height: 8,
              content: {
                '$ref': '#/spec/panels/2_2',
              },
            },
            {
              x: 0,
              y: 31,
              width: 12,
              height: 7,
              content: {
                '$ref': '#/spec/panels/2_3',
              },
            },
            {
              x: 0,
              y: 24,
              width: 12,
              height: 7,
              content: {
                '$ref': '#/spec/panels/2_4',
              },
            },
            {
              x: 12,
              y: 24,
              width: 12,
              height: 14,
              content: {
                '$ref': '#/spec/panels/2_5',
              },
            },
            {
              x: 0,
              y: 0,
              width: 24,
              height: 7,
              content: {
                '$ref': '#/spec/panels/413f01c99e7d4a838df2482cb79174b9',
              },
            },
          ],
        },
      },
    ],
    variables: [
      {
        kind: 'ListVariable',
        spec: {
          display: {
            name: 'host',
          },
          allowAllValue: false,
          allowMultiple: false,
          sort: 'alphabetical-desc',
          plugin: {
            kind: 'PrometheusPromQLVariable',
            spec: {
              expr: 'group by (host) (caddy_http_request_duration_seconds_count{server="waf", host!="_other"})',
              labelName: 'host',
            },
          },
          name: 'host',
        },
      },
    ],
    annotations: [],
    duration: '3h',
    timezone: 'local',
    refreshInterval: '60s',
    datasources: {},
    links: [],
  },
}
