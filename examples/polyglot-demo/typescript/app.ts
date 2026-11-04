#!/usr/bin/env node
/**
 * Acme Commerce — Checkout & Order Orchestrator Microservice (TypeScript SDK)
 * Demonstrates the unified JoobQ Job & Workflow DSL (`defineJob`, `workflow`, `.step()`,
 * `input()`, `output()`, `retryPolicy()`, `compensation()`, `NonRetryableError`,
 * `worker.registerJob()`, `worker.registerWorkflow()`) mirroring `JoobQ::Job` & `JoobQPro::Workflows::DSL`.
 */

import {
  ExecutionContext,
  JoobQClient,
  JoobQWorker,
  NonRetryableError,
  compensation,
  defineJob,
  input,
  output,
  retryPolicy,
  workflow,
} from '../../../sdks/typescript/src/index.ts'

interface CheckoutAppContainer {
  serviceName: string
  region: string
  stripeMerchantAccount: string
  inventoryEndpoint: string
  reserveStock(sku: string, qty: number, tenantId: string): Promise<{ reservationId: string; warehouse: string }>
  releaseStock(reservationId: string): Promise<{ released: boolean; reservationId: string }>
  capturePayment(orderId: string, amountCents: number): Promise<{ captureId: string; settledAt: string }>
}

class InventoryOutOfStockError extends NonRetryableError {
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
      reservationId: `rsv_${tenantId}_${Math.floor(Math.random() * 90000 + 10000)}`,
      warehouse: ['us-east-nj', 'eu-central-fra', 'us-west-lax'][Math.floor(Math.random() * 3)]!,
    }
  },

  async releaseStock(reservationId: string) {
    await new Promise((r) => setTimeout(r, 15))
    return { released: true, reservationId }
  },

  async capturePayment(orderId: string, amountCents: number) {
    await new Promise((r) => setTimeout(r, 30))
    return {
      captureId: `cap_${orderId}_${amountCents}`,
      settledAt: new Date().toISOString(),
    }
  },
}

// 1. Declarative Job Definition (mirrors `JoobQ::Job`)
export const CapturePaymentJob = defineJob<CheckoutAppContainer>({
  name: 'CapturePaymentJob',
  queue: 'orders-typescript',
  retries: 3,
  encryptedFields: ['card_token'],
  async perform(payload: Record<string, any>, ctx: ExecutionContext<CheckoutAppContainer>) {
    const orderId = String(payload?.order_id ?? `ord_${Date.now()}`)
    const amountCents = Number(payload?.amount_cents ?? 12900)
    const tenantId = String(ctx.context.tenant_id ?? 'acme-retail')

    if (payload?.simulate_stock_error) {
      await ctx.app.reserveStock('SKU-BACKORDER-FAIL', 1, tenantId)
    }

    const payment = await ctx.app.capturePayment(orderId, amountCents)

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
  },
})

// 2. Declarative Workflow Definition (mirrors `JoobQPro::Workflows::DSL`)
export const OrderCheckoutWorkflow = workflow<CheckoutAppContainer>('OrderCheckoutWorkflow', {
  version: 1,
  timeoutMs: 900_000,
  taskQueue: 'orders-typescript',
})
  .step(
    'reserve-inventory',
    async (inp, ctx) => {
      const sku = String(inp?.sku ?? 'SKU-PRO-CONSOLE')
      const tenantId = String(ctx.context.tenant_id ?? 'acme-retail')
      return await ctx.app.reserveStock(sku, 1, tenantId)
    },
    {
      input: { order_id: input('order_id'), sku: input('sku') },
      retry: retryPolicy({ attempts: 3, initialMs: 500, backoff: 2.0 }),
      compensate: compensation(
        async (inp, ctx) => await ctx.app.releaseStock(String(inp?.reservationId ?? 'rsv_rollback')),
        { input: output('reserve-inventory') },
      ),
    },
  )
  .step(
    'capture-stripe-payment',
    async (inp, ctx) => {
      const orderId = String(inp?.order_id ?? `ord_${Date.now()}`)
      const amountCents = Number(inp?.amount_cents ?? 24900)
      return await ctx.app.capturePayment(orderId, amountCents)
    },
    {
      input: { order_id: input('order_id'), amount_cents: input('amount_cents') },
    },
  )
  .step(
    'dispatch-go-fulfillment',
    async (inp, ctx) => {
      return await ctx.enqueueJob({
        queue: 'fulfillment-go',
        jobType: 'AllocateWarehouseShipmentJob',
        payload: {
          order_id: inp?.order_id ?? `ord_${Date.now()}`,
          reservation_id: inp?.reservation_id,
          warehouse: inp?.warehouse ?? 'us-east-nj',
          capture_id: inp?.capture_id,
        },
      })
    },
    {
      input: {
        order_id: input('order_id'),
        reservation_id: output('reserve-inventory', 'reservationId'),
        warehouse: output('reserve-inventory', 'warehouse'),
        capture_id: output('capture-stripe-payment', 'captureId'),
      },
    },
  )

const gatewayUrl = process.env.JOOBQ_GATEWAY_URL ?? 'http://127.0.0.1:8080'
const sdkToken = process.env.JOOBQUI_SDK_TOKEN ?? 'demo-polyglot-sdk-token'
const workerId = process.env.JOOBQ_WORKER_ID ?? `ts-checkout-api-${process.pid}`

const client = new JoobQClient(gatewayUrl, sdkToken, {
  contextProvider: () => ({
    origin_service: appContainer.serviceName,
    region: appContainer.region,
  }),
})

const worker = new JoobQWorker<CheckoutAppContainer>(client, {
  workerId,
  appContext: appContainer,
  concurrency: 6,
  serviceName: appContainer.serviceName,
  team: process.env.JOOBQ_TEAM ?? 'commerce-checkout',
})

worker.use(async (ctx, next) => {
  await ctx.heartbeat(30000)
  return await next()
})

worker.registerJob(CapturePaymentJob).registerWorkflow(OrderCheckoutWorkflow)

process.on('SIGINT', async () => {
  await worker.stop().catch(() => {})
  process.exit(0)
})
process.on('SIGTERM', async () => {
  await worker.stop().catch(() => {})
  process.exit(0)
})

console.log(`[typescript] Starting ${appContainer.serviceName} worker=${workerId} queues=orders-typescript`)
await worker.start(350)
