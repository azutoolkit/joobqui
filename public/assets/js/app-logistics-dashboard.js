/**
 *  Logistics Dashboard
 */

'use strict';

(function () {
  let borderColor, labelColor, headingColor, legendColor;

  if (isDarkStyle) {
    borderColor = config.colors_dark.borderColor;
    labelColor = config.colors_dark.textMuted;
    headingColor = config.colors_dark.headingColor;
    legendColor = config.colors_dark.bodyColor;
  } else {
    borderColor = config.colors.borderColor;
    labelColor = config.colors.textMuted;
    headingColor = config.colors.headingColor;
    legendColor = config.colors.bodyColor;
  }

  // Chart Colors
  const chartColors = {
    donut: {
      series1: config.colors.success,
      series2: '#53D28C',
      series3: '#7EDDA9',
      series4: '#A9E9C5'
    },
    line: {
      series1: config.colors.warning,
      series2: config.colors.primary,
      series3: '#7367f029',
      series4: config.colors.danger,
    }
  };

  // Shipment statistics Chart
  // --------------------------------------------------------------------
  const redisCPUUsageEl = document.querySelector('#redisCPUUsage'),
    redisMemoryUsageEl = document.querySelector('#redisMemoryUsage'),
    redisMemoryUsageData = redisMemoryUsage.dataset.series,
    redisMemoryUsageConfig = {
      chart: {
        height: 145,
        sparkline: {
          enabled: true
        },
        parentHeightOffset: 0,
        type: 'radialBar'
      },
      colors: [config.colors.warning],
      series: [redisMemoryUsageData.replace("%", "")],
      plotOptions: {
        radialBar: {
          offsetY: 0,
          startAngle: -90,
          endAngle: 90,
          hollow: {
            size: '65%'
          },
          track: {
            strokeWidth: '45%',
            background: borderColor
          },
          dataLabels: {
            name: {
              show: false
            },
            value: {
              fontSize: '24px',
              color: headingColor,
              fontWeight: 500,
              offsetY: -5
            }
          }
        }
      },
      grid: {
        show: false,
        padding: {
          bottom: 5
        }
      },
      stroke: {
        lineCap: 'round'
      },
      labels: ['Progress'],
      responsive: [
        {
          breakpoint: 1442,
          options: {
            chart: {
              height: 100
            },
            plotOptions: {
              radialBar: {
                hollow: {
                  size: '55%'
                },
                dataLabels: {
                  value: {
                    fontSize: '16px',
                    offsetY: -1
                  }
                }
              }
            }
          }
        },
        {
          breakpoint: 1200,
          options: {
            chart: {
              height: 228
            },
            plotOptions: {
              radialBar: {
                hollow: {
                  size: '75%'
                },
                track: {
                  strokeWidth: '50%'
                },
                dataLabels: {
                  value: {
                    fontSize: '26px'
                  }
                }
              }
            }
          }
        },
        {
          breakpoint: 890,
          options: {
            chart: {
              height: 180
            },
            plotOptions: {
              radialBar: {
                hollow: {
                  size: '70%'
                }
              }
            }
          }
        },
        {
          breakpoint: 426,
          options: {
            chart: {
              height: 142
            },
            plotOptions: {
              radialBar: {
                hollow: {
                  size: '70%'
                },
                dataLabels: {
                  value: {
                    fontSize: '22px'
                  }
                }
              }
            }
          }
        },
        {
          breakpoint: 376,
          options: {
            chart: {
              height: 105
            },
            plotOptions: {
              radialBar: {
                hollow: {
                  size: '60%'
                },
                dataLabels: {
                  value: {
                    fontSize: '18px'
                  }
                }
              }
            }
          }
        }
      ]
    };

  const shipmentEl = document.querySelector('#shipmentStatisticsChart'),
    seriesData = JSON.parse(shipmentEl.dataset.series),
    shipmentConfig = {
      chart: {
        height: 420,
        width: '100%',
        type: 'line',
        stacked: false,
        parentHeightOffset: 0,
        toolbar: { show: false },
        zoom: { enabled: false },
      },
      colors: [chartColors.line.series1, chartColors.line.series2],
      plotOptions: {
        bar: {
          columnWidth: '40%',
          startingShape: 'rounded',
          endingShape: 'rounded',
          borderRadius: 4
        }
      },
      fill: {
        opacity: [1, 1]
      },
      grid: {
        strokeDashArray: 8,
        borderColor
      },
      legend: {
        show: true,
        position: 'bottom',
        markers: {
          width: 8,
          height: 8,
          offsetX: -3
        },
        height: 40,
        itemMargin: {
          horizontal: 10,
          vertical: 0
        },
        fontSize: '15px',
        fontFamily: 'Public Sans',
        fontWeight: 400,
        labels: {
          colors: headingColor,
          useSeriesColors: false
        },
        offsetY: 10
      },
      stroke: {
        curve: 'smooth',
        width: [0, 3],
        lineCap: 'round'
      },
      markers: {
        size: 5,
        colors: [config.colors.white],
        strokeColors: chartColors.line.series4,
        hover: { size: 6 },
        borderRadius: 4
      },
      series: seriesData,
      xaxis: {
        tickAmount: 5,
        type: 'datetime',
        labels: {
          style: {
            colors: labelColor,
            fontSize: '13px',
            fontWeight: 400
          },
          formatter: function (val) {
            // Shorten date time to just time
            return new Date(val).toLocaleTimeString('en', {
              hour: 'numeric',
              minute: '2-digit',
              second: '2-digit'
            });
          }
        },
      },
      yaxis: [
        {
          min: 0,
          tickAmount: 4,
          title: {
            text: 'Enqueued'
          },
          labels: {
            style: {
              colors: labelColor,
              fontSize: '13px',
              fontFamily: 'Public Sans',
              fontWeight: 400
            },
            formatter: function (val) {
              return val.toFixed(0);
            }
          }
        }
      ],

    };


  if (typeof shipmentEl !== undefined && shipmentEl !== null) {
    const shipment = new ApexCharts(shipmentEl, shipmentConfig);
    const redisMemoryUsageChart = new ApexCharts(redisMemoryUsageEl, redisMemoryUsageConfig);

    redisMemoryUsageChart.render();

    const redisCPUUsageConfig = structuredClone(redisMemoryUsageConfig);
    redisCPUUsageConfig.series = [redisCPUUsageEl.dataset.series.replace("%", "")];
    const redisCPUUsageChart = new ApexCharts(redisCPUUsageEl, redisCPUUsageConfig);
    redisCPUUsageChart.render();



    shipment.render();

    const elements = {
      errorsPerSecond: 'errors_per_second',
      jobWaitTime: 'job_wait_time',
      jobExecutionTime: 'job_execution_time',
      errorRateTrend: 'error_rate_trend',
      averageJobsInFlight: 'average_jobs_in_flight',
      workerUtilization: 'worker_utilization',
      failedJobRate: 'failed_job_rate',
      queueReductionRate: 'queue_reduction_rate',
      allDeadJobs: 'dead',
      allRetriedJobs: 'retried',
      allQueueSize: 'current_size',
      totalCompletedJobs: 'completed',
    };

    function updateShipmentSeries() {
      $.getJSON('/joobq/metrics', function (response) {
        for (const [elementId, responseKey] of Object.entries(elements)) {
          const value = response.stats[responseKey];
          // Format numeric values to 2 decimal places
          let formattedValue = value;
          if (typeof value === 'number' || (!isNaN(parseFloat(value)) && value !== null && value !== undefined)) {
            const numValue = parseFloat(value);
            formattedValue = numValue.toFixed(2);
          }
          document.querySelector(`#${elementId}`).innerHTML = formattedValue;
        }
        redisMemoryUsageChart.updateSeries([response.redis_info.used_memory_peak_perc.replace("%", "")]);
        redisCPUUsageChart.updateSeries([response.redis_info.cpu_usage]);
        shipment.updateSeries(response.overtime_series, true);
      });
    }

    setInterval(updateShipmentSeries, 5000);
  }

  // Reasons for delivery exceptions Chart
  // --------------------------------------------------------------------
  const deliveryExceptionsChartE1 = document.querySelector('#deliveryExceptionsChart'),
    deliveryExceptionsChartConfig = {
      chart: {
        height: 420,
        parentHeightOffset: 0,
        type: 'donut'
      },
      labels: ['Incorrect address', 'Weather conditions', 'Federal Holidays', 'Damage during transit'],
      series: [13, 25, 22, 40],
      colors: [
        chartColors.donut.series1,
        chartColors.donut.series2,
        chartColors.donut.series3,
        chartColors.donut.series4
      ],
      stroke: {
        width: 0
      },
      dataLabels: {
        enabled: false,
        formatter: function (val, opt) {
          return parseInt(val) + '%';
        }
      },
      legend: {
        show: true,
        position: 'bottom',
        offsetY: 10,
        markers: {
          width: 8,
          height: 8,
          offsetX: -3
        },
        itemMargin: {
          horizontal: 15,
          vertical: 5
        },
        fontSize: '13px',
        fontFamily: 'Public Sans',
        fontWeight: 400,
        labels: {
          colors: headingColor,
          useSeriesColors: false
        }
      },
      tooltip: {
        theme: false
      },
      grid: {
        padding: {
          top: 15
        }
      },
      plotOptions: {
        pie: {
          donut: {
            size: '77%',
            labels: {
              show: true,
              value: {
                fontSize: '24px',
                fontFamily: 'Public Sans',
                color: headingColor,
                fontWeight: 500,
                offsetY: -20,
                formatter: function (val) {
                  return parseInt(val) + '%';
                }
              },
              name: {
                offsetY: 30,
                fontFamily: 'Public Sans'
              },
              total: {
                show: true,
                fontSize: '15px',
                fontFamily: 'Public Sans',
                color: legendColor,
                label: 'AVG. Exceptions',
                formatter: function (w) {
                  return '30%';
                }
              }
            }
          }
        }
      },
      responsive: [
        {
          breakpoint: 420,
          options: {
            chart: {
              height: 360
            }
          }
        }
      ]
    };
  if (typeof deliveryExceptionsChartE1 !== undefined && deliveryExceptionsChartE1 !== null) {
    const deliveryExceptionsChart = new ApexCharts(deliveryExceptionsChartE1, deliveryExceptionsChartConfig);
    deliveryExceptionsChart.render();
  }
})();
