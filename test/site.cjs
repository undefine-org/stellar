// Run with Playwright and a local Chromium after building dist/site.
const assert = require('node:assert/strict')
const {pathToFileURL} = require('node:url')
const {chromium} = require('playwright')

async function test(browser, width) {
  const page = await browser.newPage({
    viewport: {width, height: width === 320 ? 650 : 850},
    reducedMotion: width === 1440 ? 'no-preference' : 'reduce'
  })
  const errors = []
  page.on('pageerror', e => errors.push(e.message))
  page.setDefaultTimeout(5000)
  await page.goto(process.argv[2] || pathToFileURL('dist/site/index.html').href)
  const fits = async () => assert(await page.evaluate(() =>
    document.documentElement.scrollWidth <= innerWidth &&
    document.querySelector('canvas').width > 0))
  await fits()
  async function capture(scene) {
    await fits()
    if (process.env.SCREENSHOTS) {
      await page.evaluate(() => Promise.all(document.getAnimations().map(a=>a.finished)))
      await page.screenshot({path:process.env.SCREENSHOTS+'/'+width+'-'+scene+'.png',fullPage:true})
    }
  }
  const runs = await page.evaluate(() => sky.runs)
  assert.deepEqual(runs.map(r=>r.route), ['room','groups','handoff'])
  for (const run of runs) {
    assert.equal(run.checks.length,3)
    assert(run.checks.every(c=>c.verdict==='witnessed'))
  }
  assert.equal(await page.locator('[data-part=beat-chip]:visible').count(),2)
  const pause = page.locator('#pause')
  if (width === 1440) {
    await page.mouse.move(960, 430)
    await pause.click()
  }
  assert.equal(await pause.getAttribute('aria-label'), 'Play motion')
  await capture('start')
  await page.click('#swap')
  const [before,after] = runs[2].snapshots
  assert.notEqual(before.service,after.service)
  assert.equal(before.shell,after.shell)
  assert.equal(before.report,after.report)
  for(const snapshot of [before,after]){
    assert.equal(await page.textContent('#service'), String(snapshot.service))
    assert.equal(await page.textContent('#shell'), String(before.shell))
    assert.equal(await page.textContent('#digest'), before.report.slice(0,10))
    if(snapshot===before) await page.click('#replace')
  }
  assert.equal(await page.textContent('#old'),before.service+' → ')
  await capture('handoff')
  await page.click('#home')
  await page.focus('#start')
  await page.keyboard.press('Enter')
  await fits()
  assert.equal(await page.locator(':focus').getAttribute('id'), 'room')
  await capture('task')
  await page.click('#inspect')
  assert(await page.isVisible('#history'))
  assert(!await page.isVisible('#diff'))
  await page.keyboard.press('Escape')
  for (const [choice, remaining] of [['room', 6], ['groups', 9]]) {
    await page.focus('#' + choice)
    await page.keyboard.press('Enter')
    assert.match(await page.textContent('#result p'), new RegExp(remaining + ' seats to spare'))
    await fits()
    await page.keyboard.press('Enter')
    assert(await page.isVisible('#installer'))
    assert((await page.textContent('code')).endsWith(' -- tour ' + choice))
    await page.keyboard.press('Escape')
    await capture(choice)
    await page.click('#inspect')
    const run = runs.find(r=>r.route===choice)
    assert.equal(await page.textContent('#before'),run.reports.original)
    assert.equal(await page.textContent('#after'),run.reports.revised)
    assert.equal(await page.textContent('#diff pre'),run.edit.replace('  +','+'))
    await page.keyboard.press('Escape')
    await page.click('#retry')
    assert(await page.isVisible('#task'))
  }
  await page.click('nav a')
  await page.waitForSelector('#report')
  assert.match(await page.textContent('#report'), /Short by 6/)
  assert.deepEqual(errors, [])
  await page.close()
  console.log('Passed at ' + width + 'px')
}

async function main() {
  const browser = await chromium.launch({executablePath:process.env.CHROME})
  try {
    for (const width of [320, 390, 768, 900, 1440]) await test(browser, width)
  } finally {
    await browser.close()
  }
}
main().catch(e => {console.error(e); process.exitCode = 1})
