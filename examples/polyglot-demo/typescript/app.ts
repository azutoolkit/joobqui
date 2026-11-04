#!/usr/bin/env node
/**
 * Acme Commerce — Checkout & Order Orchestrator Microservice (TypeScript SDK)
 * Runs natively on Node 22+/26+ using the generated TypeScript SDK (`sdks/typescript/src/index.ts`).
 * Demonstrates `ctx.app` dependency container, middleware, `ctx.step` workflow checkpoints,
 * and cross-language job chaining (`TypeScript -> Go` & `TypeScript -> Ruby`).
 */

import { ExecutionContext, JoobQClient, JoobQWorker } from '../../../sdks/typescript/src/index.ts'

interface CheckoutAppContainer {
  serviceName: string
  region: string
  stripeMerchantAccount: string
  inventoryEndpoint: string
  reserveStock(sku: string, qty: number, tenantId: string): Promise<{ reservationId: string; warehouse: string }>
  capturePayment(orderId: string, amountCents: number): Promise<{ captureId: string; settledAt: string }>
}

class InventoryOutOfStockError extends Error {
  constructor(message: string) {
    super(message)
    this.name = 'InventoryOutOfStockError'
  }
}

const appContainer: CheckoutAppContainer = {
  serviceName: 'checkout-orchestrator-service',
  region: process.env.APP_REGION ?? 'us-east-1',
  stripeMerchantAccount: 'acct_acme_global_01',
  inventoryEndpoint: 'https://inventory.internal.acme.test',

  async reserveStock(sku: string, qty: number, tenantId: string) {
    await new Promise((r) => setTimeout(r, 25))
    if (sku === 'SKU-BACKORDER-FAIL') {
      throw new InventoryOutOfStockError(`SKU ${sku} has 0 allocatable units in region for tenant ${tenantId}`)
    }
    return {
      reservationId: `rsv_${ tenantId }_${ Math.floor(Math.random() * 90000 + 10000) }`,
      warehouse: ['us-east-nj', 'eu-central-fra', 'us-west-lax'][Math.floor(Math.random() * 3)],
    }
  },

  async capturePayment(orderId: string, amountCents: number) {
    await new Promise((r) => setTimeout(r, 30))
    return {
      captureId: `cap_${ orderId }_${ amountCents }`,
      settledAt: new Date().toISOString(),
    }
  },
}

const gatewayUrl = process.env.JOOBQ_GATEWAY_URL ?? 'http://127.0.0.1:8080'
const sdkToken = process.env.JOOBQUI_SDK_TOKEN ?? 'demo-polyglot-sdk-token'
const workerId = process.env.JOOBQ_WORKER_ID ?? `ts-checkout-api-${ process.pid }`
const queues = ['orders-typescript']

const client = new JoobQClient(gatewayUrl, sdkToken, {
  contextProvider: () => ({
    origin_service: appContainer.serviceName,
    region: appContainer.region,
  }),
})

const worker = new JoobQWorker<CheckoutAppContainer>(client, {
  workerId,
  taskQueues: queues,
  appContext: appContainer,
  concurrency: 6,
  serviceName: appContainer.serviceName,
})

// Middleware: extend lease & attach tenant metadata
worker.use(async (ctx, next) => {
  await ctx.heartbeat(30000)
  return await next()
})

// 1. Job Handler: CapturePaymentJob (often chained from Python FraudRiskAssessmentJob)
worker.handleJob('CapturePaymentJob', async (payload: Record<string, any>, ctx: ExecutionContext<CheckoutAppContainer>) => {
  const orderId = String(payload?.order_id ?? `ord_${ Date.now() }`)
  const amountCents = Number(payload?.amount_cents ?? 12900)
  const tenantId = String(ctx.context.tenant_id ?? 'acme-retail')

  if (payload?.simulate_stock_error) {
    await ctx.app.reserveStock('SKU-BACKORDER-FAIL', 1, tenantId)
  }

  const payment = await ctx.app.capturePayment(orderId, amountCents)

  // Chain downstream physical warehouse shipment to the Go Logistics service
  await ctx.enqueueJob({
    queue: 'fulfillment-go',
    jobType: 'AllocateWarehouseShipmentJob',
    payload: {
      order_id: orderId,
      capture_id: payment.captureId,
      warehouse: 'us-east-nj',
      items_count: Number(payload?.items_count ?? 2),
    },
  })

  return {
    order_id: orderId,
    capture_id: payment.captureId,
    settled_at: payment.settledAt,
    tenant_id: tenantId,
  }
})

// 2. Workflow Handler: OrderCheckoutWorkflow
worker.handleWorkflow('OrderCheckoutWorkflow', async (input: Record<string, any>, ctx: ExecutionContext<CheckoutAppContainer>) => {
  const orderId = String(input?.order_id ?? `ord_${ Date.now() }`)
  const sku = String(input?.sku ?? 'SKU-PRO-CONSOLE')
  const amountCents = Number(input?.amount_cents ?? 24900)
  const tenantId = String(ctx.context.tenant_id ?? 'acme-retail')

  const stock = await ctx.step('reserve-inventory', async () => {
    return await ctx.app.reserveStock(sku, 1, tenantId)
  })

  const payment = await ctx.step('capture-stripe-payment', async () => {
    return await ctx.app.capturePayment(orderId, amountCents)
  })

  const fulfillment = await ctx.step('dispatch-go-fulfillment', async () => {
    return await ctx.enqueueJob({
      queue: 'fulfillment-go',
      jobType: 'AllocateWarehouseShipmentJob',
      payload: {
        order_id: orderId,
        reservation_id: stock.reservationId,
        warehouse: stock.warehouse,
        capture_id: payment.captureId,
      },
    })
  })

  return {
    order_id: orderId,
    reservation_id: stock.reservationId,
    warehouse: stock.warehouse,
    capture_id: payment.captureId,
    fulfillment_jid: fulfillment.jid,
  }
})

process.on('SIGINT', async () => {
  await worker.stop().catch(() => {})
  process.exit(0)
})
process.on('SIGTERM', async () => {
  await worker.stop().catch(() => {})
  process.exit(0)
})

console.log(`[typescript] Starting ${ appContainer.serviceName } worker=${ workerId } queues=${ queues.join(',') }`)
await worker.start(350)
