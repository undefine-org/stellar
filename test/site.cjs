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
      await page.evaluate(() => Promise.allSettled(document.getAnimations().map(a=>a.finished)))
      await page.screenshot({path:process.env.SCREENSHOTS+'/'+width+'-'+scene+'.png',fullPage:true})
    }
  }
  await page.waitForFunction(()=>document.querySelectorAll('.job.complete').length>=3)
  const evidence=await page.evaluate(()=>model)
  assert.equal(evidence.fleet.workers.length,6)
  assert(evidence.checks.every(c=>c.verdict==='proven'))
  assert(evidence.handoff.checks.every(c=>c.verdict==='witnessed'))
  assert.equal(await page.locator('#links span').count(),8)
  await page.click('#docs')
  assert.match(await page.innerText('#detail'),/VM 3/)
  await page.click('#docs')
  await capture('code')
  await page.click('#fleet')
  assert.equal(await page.locator('#matrix i').count(),500)
  assert.equal(await page.locator('#matrix .slow').count(),52)
  await page.click('#slowest')
  const peak=Math.max(...evidence.batches.flatMap(b=>b.ready_ms))
  assert((await page.innerText('#batchinfo')).includes(peak+' ms'))
  await page.click('#matrix button:nth-child(4)')
  assert.equal(await page.inputValue('#batch'),'4')
  await capture('fleet')
  await page.click('#team')
  assert.match(await page.inputValue('#brief'),/22 files/)
  await page.fill('#brief','Release notes for the team')
  const download=page.waitForEvent('download')
  await page.click('#save')
  const fs=require('node:fs')
  assert.equal(fs.readFileSync(await (await download).path(),'utf8'),'Release notes for the team')
  await page.click('#reset')
  await capture('team')
  const requests=[]
  page.on('request',req=>{if(/^https?:/.test(req.url()))requests.push(req.url())})
  await page.click('#personal')
  const one=await page.screenshot()
  await page.click('#files')
  const two=await page.screenshot()
  assert(!one.equals(two))
  await page.setInputFiles('#input',[one,two,one].map((buffer,i)=>({name:'capture-'+i+'.png',mimeType:'image/png',buffer})))
  await page.waitForSelector('#results details')
  assert.equal(await page.locator('#results details').count(),1)
  await page.click('#results summary')
  const list=page.waitForEvent('download')
  await page.click('#download')
  const groups=JSON.parse(fs.readFileSync(await (await list).path(),'utf8'))
  assert.deepEqual(groups[0].names.sort(),['capture-0.png','capture-2.png'])
  await capture('personal')
  await page.click('#clear')
  assert.equal(await page.locator('#results details').count(),0)
  assert.deepEqual(requests,[])
  await page.click('#handoff')
  const [before,after]=evidence.handoff.snapshots
  assert.equal(await page.textContent('#process'),before.service+' → '+after.service)
  assert.notEqual(before.service,after.service)
  assert.equal(before.shell,after.shell)
  assert.equal(before.report,after.report)
  await capture('handoff')
  await page.click('#get')
  assert(await page.isVisible('#install'))
  await page.keyboard.press('Escape')
  await page.click('#about')
  assert(await page.isVisible('#methods'))
  await page.keyboard.press('Escape')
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
