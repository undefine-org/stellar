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
  const pause = page.locator('#pause')
  if (width === 1440) {
    await page.mouse.move(960, 430)
    await pause.click()
  }
  assert.equal(await pause.getAttribute('aria-label'), 'Play motion')
  await page.focus('#start')
  await page.keyboard.press('Enter')
  await fits()
  assert.equal(await page.locator(':focus').getAttribute('id'), 'room')
  for (const [choice, remaining] of [['room', 6], ['groups', 9]]) {
    await page.focus('#' + choice)
    await page.keyboard.press('Enter')
    assert.match(await page.textContent('#result p'), new RegExp(remaining + ' seats to spare'))
    await fits()
    await page.keyboard.press('Enter')
    assert(await page.isVisible('dialog'))
    assert((await page.textContent('code')).endsWith(' -- tour ' + choice))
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
