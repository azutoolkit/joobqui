// Smoke the running script/dev stack. All mutations target its sample environment.
import { chromium } from '../../frontend/node_modules/@playwright/test/index.mjs';
import { readFile } from 'node:fs/promises';
import assert from 'node:assert/strict';
const root = new URL('../../', import.meta.url);
const password = (await readFile(new URL('secrets/local-development/password', root), 'utf8')).trim();
const deployment = JSON.parse(await readFile(new URL('secrets/local-development/environment.json', root), 'utf8'));
const origin = 'https://localhost:4443';
const base = `${origin}/v1/environments/${deployment.environment_id}/console/api/v1`;
const browser = await chromium.launch({ headless: true, channel: 'chrome' });
try {
  const context = await browser.newContext({ ignoreHTTPSErrors: true });
  const page = await context.newPage();
  const errors = [], sockets = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('websocket', socket => { socket.on('framereceived', () => sockets.push(socket.url())); });
  await page.goto(origin + '/ui/');
  await page.getByLabel('Email', { exact: true }).fill('developer@example.test');
  await page.getByLabel('Password', { exact: true }).fill(password);
  await page.getByRole('button', { name: 'Open console' }).click();
  await page.getByLabel('Email', { exact: true }).waitFor({ state: 'hidden' });
  const headers = { 'X-Organization-ID': deployment.organization_id, 'X-Requested-With': 'joobqui' };
  async function api(path, method = 'GET', data) {
    const response = await context.request.fetch(base + path, { method, headers, ...(data === undefined ? {} : { data }) });
    assert.ok(response.ok(), `${method} ${path}: ${response.status()} ${await response.text()}`);
    return response.status() === 204 ? null : await response.json();
  }
  const capabilities = await api('/capabilities');
  assert.equal(capabilities.features.workflow_archive, true);
  assert.equal(capabilities.features.workflow_retention, true);
  assert.ok((await api('/queues')).items.some(queue => queue.name === 'test'));
  for (const path of ['/jobs?state=waiting&queue=test', '/dlq', '/workers', '/schedules', '/workflows', '/workflow-definitions', '/workflow-builds', '/workflow-schedules', '/workflow-scheduler', '/workflow-retention', '/workflow-archive', '/workflow-attributes', '/alerts', '/notification-channels', '/telemetry/summary']) await api(path);
  const archived = await api('/workflow-archive');
  assert.ok(archived.items.length > 0, 'Expected at least one archived workflow run');
  await api(`/workflow-archive/${encodeURIComponent(archived.items[0].id)}`);
  await api(`/workflow-archive/${encodeURIComponent(archived.items[0].id)}/replay`, 'POST', {});
  await api('/queues/test/pause', 'POST', {});
  assert.equal((await api('/queues')).items.find(queue => queue.name === 'test').paused, true);
  await api('/queues/test/resume', 'POST', {});
  assert.equal((await api('/queues')).items.find(queue => queue.name === 'test').paused, false);
  const started = await api('/workflows', 'POST', { name: 'smoke-test', input: {} });
  await api(`/workflows/${started.id}`);
  await api(`/workflows/${started.id}/history`);
  const download = await context.request.get(base + '/export/queues?format=csv&organization_id=' + deployment.organization_id);
  assert.equal(download.status(), 200); assert.match(await download.text(), /test/);
  for (const path of ['/users', '/tokens', '/accounts']) assert.equal((await context.request.get(base + path, { headers })).status(), 404);
  assert.equal((await context.request.get(`${origin}/v1/environments/00000000-0000-0000-0000-000000000000/console/api/v1/queues`, { headers })).status(), 404);
  assert.equal((await context.request.post(base + '/queues/test/pause', { data: {} })).status(), 403);
  assert.equal((await context.request.get('https://localhost:4445/api/v1/queues')).status(), 401);
  assert.equal((await context.request.get('https://localhost:4445/ui/')).status(), 404);
  for (const [route, heading] of [['queues', 'Queues'], ['jobs', 'Jobs'], ['dlq', 'Dead letters'], ['workers', 'Workers'], ['schedules', 'Schedules'], ['workflows', 'Workflows'], ['workflow-builds', 'Worker builds'], ['workflow-schedules', 'Workflow schedules'], ['workflow-archive', 'Workflow archive'], ['alerts', 'Alerts'], ['environment-settings', 'Settings']]) {
    await page.goto(origin + '/ui/' + route);
    await page.getByRole('heading', { name: heading, exact: true }).first().waitFor({ timeout: 15000 });
    if (route === 'workflow-archive') {
      assert.equal(await page.getByTestId('archive-off').count(), 0, 'Expected workflow archive to be enabled');
      await page.getByTestId(`archived-${archived.items[0].id}`).waitFor({ timeout: 15000 });
    }
    console.log('PASS page:', route);
  }
  await page.goto(origin + '/ui/queues');
  await page.getByRole('heading', { name: 'Queues', exact: true }).waitFor();
  const queue = page.getByTestId('queue-test');
  await queue.getByRole('button', { name: 'Pause', exact: true }).click();
  await queue.getByRole('button', { name: 'Resume', exact: true }).waitFor();
  assert.equal((await api('/queues')).items.find(queue => queue.name === 'test').paused, true);
  await queue.getByRole('button', { name: 'Resume', exact: true }).click();
  await queue.getByRole('button', { name: 'Pause', exact: true }).waitFor();
  assert.equal((await api('/queues')).items.find(queue => queue.name === 'test').paused, false);
  await page.goto(origin + '/ui/queues/test');
  await page.getByRole('heading', { name: 'test', exact: true }).waitFor();
  await page.goto(origin + '/ui/workflows/' + started.id);
  await page.getByRole('heading', { name: 'smoke-test', exact: true }).waitFor();
  await page.goto(origin + '/ui/queues');
  await page.getByTestId('queue-test').waitFor();
  await page.screenshot({ path: new URL('tmp/console-dev/queues.png', root).pathname, fullPage: true });
  await page.setViewportSize({ width: 390, height: 844 });
  assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth), 'Mobile layout overflows');
  assert.equal(errors.length, 0, errors.join('\n'));
  assert.ok(sockets.length > 0, 'No live stream frames received');
  assert.ok(sockets.every(url => url.startsWith('wss://localhost:4443/v1/environments/')));
  const logout = await context.request.delete(origin + '/v1/console/session', { headers });
  assert.ok(logout.ok());
  await page.getByLabel('Email', { exact: true }).waitFor({ timeout: 12000 });
  console.log('PASS: sign-out revokes the live connection and returns to SaaS sign-in');
  console.log('PASS: one sign-in, operational reads/writes, exports, CSRF, private service, tenant isolation, pages and live stream');
  console.log('Capabilities:', JSON.stringify(capabilities.features));
} finally { await browser.close(); }
