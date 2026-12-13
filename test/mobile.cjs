// node test/mobile.cjs [rendered-page.html] with Playwright and Chromium.
// No live account, real notifications or outbound actions.
const assert = require('node:assert/strict');
const { execFileSync } = require('node:child_process');
const fs = require('node:fs');
const path = require('node:path');
const { chromium } = require('playwright');

function render() {
  if (process.argv[2]) return fs.readFileSync(process.argv[2]);
  const tmp = fs.mkdtempSync(path.join(require('node:os').tmpdir(), 'loomux-web-'));
  try {
    fs.mkdirSync(path.join(tmp, 'stellar'));
    fs.symlinkSync(path.resolve(__dirname, '../loom-mux'), path.join(tmp, 'stellar/core'));
    fs.writeFileSync(path.join(tmp, 'render.ec'),
      '(ns test.render (:require [stellar.core.web-ui :as ui])) (println (ui/render-page))');
    return execFileSync(process.env.LOOM_TUI_EC || 'enchant-native',
      ['--cold', '-p', tmp, 'run', path.join(tmp, 'render.ec')]);
  } finally {
    fs.rmSync(tmp, { recursive: true });
  }
}

const html = render();
async function exercise(browser, width) {
  const page = await browser.newPage({
    viewport: { width, height: 740 }, isMobile: true, hasTouch: true,
    serviceWorkers: 'block', reducedMotion: 'reduce',
  });
  const errors = [], actions = [];
  page.on('pageerror', e => errors.push(e.message));
  page.setDefaultTimeout(4000);
  const local = { host: 'local', pane_id: 'p1', tab_id: 't1', harness: 'codex', project: 'Calendar', project_order: 1,
    tab_name: "Sam's calendar", state: 'working', summary: 'Checking dates' };
  const triage = [local, { ...local, host: 'build', tab_name: 'Website' },
    { ...local, pane_id: 'p2', tab_id: 't2', state: 'blocked', tab_name: 'Choose a date', project: 'Scheduling', project_order: 0 },
    { ...local, pane_id: 'p3', tab_id: 't3', tab_name: 'Saved work', bucket: 'parked', park_note: 'waiting for feedback', project_order: 2 },
    { ...local, pane_id: 'p4', tab_id: 't4', tab_name: 'Release', state: 'done', project_order: 3 }];
  let version = 1, fail = true, slow = false, messages = [];
  await page.route('**/*', async route => {
    const request = route.request(), url = new URL(request.url());
    const host = url.searchParams.get('host');
    switch (url.pathname) {
      case '/': return route.fulfill({ contentType: 'text/html', body: html });
      case '/api/state': return route.fulfill({ json: { session: 'Work', triage, messages, prompts: [{ id: 'p', title: 'Explain' }] } });
      case '/api/action':
        actions.push(request.postDataJSON());
        return route.fulfill({ json: fail ? { ok: false, error: 'Unavailable' } : { ok: true } });
      case '/api/pane': {
        const reply = { ok: true, hash: String(version), source: 'transcript',
          content: '<pre>Live shell</pre>', blocks: [
            { id: 'user', type: 'user', text: 'Check availability' },
            { id: 'answer', type: 'assistant', markdown: host + ' answer ' + version },
          ] };
        if (version === 4) {
          reply.state = 'blocked';
          reply.approval = { title: 'Confirm', options: [{ label: 'Allow once', keys: '1\r' }] };
          reply.chips = ['Continue'];
        }
        if (slow && host === 'local') await new Promise(resolve => setTimeout(resolve, 400));
        return route.fulfill({ json: reply });
      }
      case '/api/snapshots':
        return route.fulfill({ json: { ok: true, snapshots: [{ tx: 1, plain: 'Past output' }] } });
      default: return route.fulfill({ status: 404 });
    }
  });
  await page.goto('http://loomux.test/');
  const byId = id => page.locator('#' + id);
  const input = byId('vtInput');
  const groups = page.locator('.group-name');
  const mode = name => page.locator('[data-now-mode="' + name + '"]');
  await page.getByText('Scheduling', { exact: true }).first().waitFor();
  assert.deepEqual(await groups.allTextContents(), ['Scheduling', 'Calendar', 'build · Calendar']);
  const calendar = page.locator('.rail-group').nth(1);
  assert.deepEqual(await calendar.locator('.row-title').allTextContents(), [local.tab_name, 'Release', 'Saved work']);
  await calendar.locator('.group-toggle').click();
  await page.evaluate(() => render(true));
  assert.equal(await calendar.locator('.session-open').count(), 0);
  await byId('nowFold').click();
  assert.equal(await page.locator('.rail-body').count(), 0);
  await byId('nowFold').click();
  await mode('parked').click();
  assert.deepEqual(await groups.allTextContents(), ['Parked']);
  await page.locator('.session-tools').click();
  assert(await page.getByText('Resume', { exact: true }).isVisible());
  await mode('status').click();
  assert.deepEqual(await groups.allTextContents(), ['Needs you', 'Running', 'Idle']);
  await page.reload();
  await page.locator('.group-name').first().waitFor();
  assert.equal(await mode('status').getAttribute('aria-pressed'), 'true');
  await byId('nowSearch').fill('FEEDBACK');
  assert.deepEqual(await groups.allTextContents(), ['Parked']);
  assert.equal(await page.locator('.row-title').first().textContent(), 'Saved work');
  await byId('nowSearch').fill('nonsense');
  assert(await page.getByText('No matching sessions').isVisible());
  await mode('project').click();
  assert.equal(await byId('nowSearch').inputValue(), '');
  assert(await byId('nowBar').evaluate(el => el.scrollWidth <= el.clientWidth));
  await byId('nowAttention').click();
  assert.equal(await groups.first().textContent(), 'Needs you');
  await mode('project').click();
  await page.getByText('Review', { exact: true }).click();
  await page.getByText('Live shell').waitFor();
  await page.locator('#vtBackdrop [title="Close"]').click();
  await page.locator('.session-card').first().click();
  await page.getByText('local answer 1').waitFor();
  assert.equal(await byId('vtTitle').textContent(), local.tab_name);
  assert(await page.locator('#vtBackdrop .sheet-hdr').evaluate(el => el.scrollWidth <= el.clientWidth));
  assert(await byId('vtSend').evaluate(el => el.getBoundingClientRect().right <= innerWidth));
  // Exercise the real feed at each width, including content wider than the phone.
  await page.evaluate(() => {
    const blocks = openPane.lastBlocks;
    renderAgentFeed({ blocks: [blocks[0], { ...blocks[1], markdown: [
      '## Available times', 'The team is free', 'on **Friday**.', '',
      '- Morning', '- Afternoon', '', 'Use `**local**` time.',
      '```text', 'Friday '.repeat(25), '```',
    ].join('\n') }] });
    openPane.lastBlocks = blocks;
  });
  assert.equal(await page.locator('.af-asst h3').textContent(), 'Available times');
  assert.deepEqual(await page.locator('.af-asst p').allTextContents(), ['The team is free on Friday.', 'Use **local** time.']);
  assert.equal(await page.locator('.af-asst li').count(), 2);
  assert(await page.locator('.af-code-pre').evaluate(el => el.scrollWidth > el.clientWidth));
  assert(await byId('agentFeed').evaluate(el => el.scrollWidth <= el.clientWidth));
  await page.evaluate(() => renderAgentFeed({ blocks: openPane.lastBlocks }));
  assert.equal(await byId('paneSwitcherBar').isVisible(), false);
  await byId('readerOptions').click();
  await page.getByLabel('Larger text').click();
  assert.equal(await page.locator('.af-asst').evaluate(el => getComputedStyle(el).fontSize), '18px');
  assert.equal(await page.evaluate(() => localStorage.getItem('loom-reading-size')), '18');
  await page.getByText('Reset', { exact: true }).click();
  await byId('readerOptions').click();
  await page.setViewportSize({ width, height: 400 });
  await input.fill('one\ntwo\nthree');
  assert(await byId('vtSend').evaluate(el => el.getBoundingClientRect().bottom <= innerHeight));
  assert(await byId('agentFeed').evaluate(el => el.clientHeight >= 100));
  await page.setViewportSize({ width, height: 740 });
  await input.fill('my draft');
  await byId('vtSend').click();
  await page.waitForFunction(() => !document.getElementById('vtSend').disabled);
  assert.equal(await input.inputValue(), 'my draft');
  assert.equal(await page.locator('.optimistic').count(), 0);

  // Keep a selection across a refresh, then catch up even when the hash stays the same.
  await page.locator('.af-asst').evaluate(el => window.getSelection().selectAllChildren(el));
  version++;
  await page.evaluate(() => pollPane());
  await page.getByText('local answer 1').waitFor();
  await page.evaluate(() => { window.getSelection().removeAllRanges(); return pollPane(); });
  await page.getByText('local answer 2').waitFor();

  slow = true;
  version++;
  await page.evaluate(() => { pollPane(); });
  await byId('sessionPicker').click();
  await page.locator('.pane-sw-pill').filter({ hasText: 'Website' }).click();
  await page.getByText('build answer 3').waitFor();
  await page.waitForTimeout(450);
  assert.equal(await page.locator('.af-asst p').textContent(), 'build answer 3');
  assert.equal(await input.inputValue(), '');
  await byId('paneMenuButton').click();
  assert.equal(await byId('vtFreezeBtn').isVisible(), false);
  await byId('paneMenuButton').click();
  fail = false;
  const before = actions.length;
  await input.fill('remote');
  await input.press('Enter');
  await input.pressSequentially('reply');
  assert.equal(await input.inputValue(), 'remote\nreply');
  assert.equal(actions.length, before);
  assert.equal(await page.locator('.optimistic').count(), 0);
  await byId('vtSend').click();
  await page.waitForFunction(() => !document.getElementById('vtInput').value);
  assert.deepEqual(actions.at(-1), { op: 'send-keys', target: 'p1', host: 'build', text: 'remote\nreply', enter: true });
  slow = false;
  await byId('sessionPicker').click();
  await page.locator('.pane-sw-pill').filter({ hasText: local.tab_name }).click();
  await page.getByText('local answer 3').waitFor();
  assert.equal(await input.inputValue(), 'my draft');
  version++;
  await page.evaluate(() => pollPane());
  await page.getByText('Allow once').waitFor();
  assert.equal(await byId('agentChipsBar').isVisible(), false);
  assert.equal(await byId('vtPromptBar').isVisible(), false);
  await page.getByText('Allow once').click();
  await page.waitForFunction(() => !openPane.approving);
  assert.deepEqual(actions.at(-1), { op: 'send-keys', target: 'p1', host: 'local', text: '1\r', enter: false });
  await byId('paneMenuButton').click();
  await byId('snapToggleBtn').click();
  await page.getByText('Past output').waitFor();
  assert.equal(await input.isVisible(), false);
  await byId('paneMenuButton').click();
  await byId('snapToggleBtn').click();
  await byId('modeVtBtn').click();
  await page.getByText('Live shell').waitFor();
  await page.locator('#vtBackdrop [title="Close"]').click();
  await page.emulateMedia({ colorScheme: 'dark' });
  assert.equal(await page.evaluate(() => getComputedStyle(document.body).backgroundColor), 'rgb(16, 26, 23)');
  await page.getByLabel('Settings', { exact: true }).click();
  await page.locator('[data-sys="0"]').click();
  assert.equal(await page.locator('html').getAttribute('data-system'), 'cassette-braun');
  await page.locator('[data-sys="3"]').click();
  await page.locator('#settingsBackdrop [aria-label="Close"]').click();
  await byId('nav-inbox').click();
  messages = ['Friday', 'Monday'].map((title,i) => ({
    id: String(i+1), title, sender: 'Sam', created: 100-i, body: 'Available after lunch.'
  }));
  await page.evaluate(() => refresh(true));
  await page.locator('.thread-card .row-title').first().click();
  await page.locator('#msgBackdrop.open').waitFor();
  const reply = byId('threadReplyIn');
  await reply.fill('Sounds good');
  await reply.press('Enter');
  assert.equal(await reply.inputValue(), 'Sounds good\n');
  await page.locator('#msgBackdrop [title="Next"]').click();
  assert.equal(await reply.inputValue(), '');
  await page.locator('#msgBackdrop [title="Previous"]').click();
  assert.equal(await reply.inputValue(), 'Sounds good\n');
  assert.deepEqual(errors, []);
  await page.close();
  console.log('Mobile checks passed at ' + width + 'px');
}

(async () => {
  const browser = await chromium.launch({
    executablePath: process.env.CHROME || execFileSync('which', ['chromium']).toString().trim(),
  });
  try {
    for (const width of [320, 390, 430]) await exercise(browser, width);
  } finally {
    await browser.close();
  }
})();
