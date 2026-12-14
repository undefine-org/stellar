const {chromium}=require('playwright')
const assert=require('node:assert/strict')
const fs=require('node:fs')
const items=[
 {choices:['Reject','Return original'],version:5,goal:'Prevent duplicate orders when checkout retries',project:'Shop',state:'decision',question:'What should happen if the cart changes?'},
 {goal:'Keep a failed check visible after handoff',project:'Stellar',state:'review'},
 {goal:'Verify namespace changes against the desktop',project:'Enchant',state:'running'}
].map((r,i)=>({...r,id:String(i).repeat(16),time:Date.now(),head:'d2247fa',tasks:['baseline','control','draft','verify','review'].map((name,n)=>({name,state:i===1||n<2?'done':n===2&&i===2?'running':'waiting',exit:n===0?1:null}))}))
;(async()=>{
 const html=fs.readFileSync(process.argv[2],'utf8')
 const browser=await chromium.launch({executablePath:process.env.CHROME})
 try{
  for(const width of [320,390,430,768]){
   const p=await browser.newPage({viewport:{width,height:844},isMobile:true,hasTouch:true})
   const errors=[]
   p.setDefaultTimeout(5000)
   p.on('pageerror',e=>errors.push(e.message))
   await p.route('**/*',r=>{
    const path=new URL(r.request().url()).pathname
    if(path==='/')return r.fulfill({contentType:'text/html',body:html})
    if(path==='/api/state')return r.fulfill({json:{ok:true,session:'stellar',triage:[],projects:[],messages:[],outcomes:items}})
    return r.fulfill({json:{ok:false}})
   })
   await p.goto('http://stellar.test/')
   await p.tap('#nav-today')
   await p.waitForSelector('.outcome')
   assert.equal(await p.locator('.outcome').count(),3)
   assert(await p.evaluate(()=>document.documentElement.scrollWidth<=innerWidth))
   if(process.env.PHONE_SHOT&&width===390)await p.screenshot({path:process.env.PHONE_SHOT})
   await p.locator('.outcome').first().tap()
   assert.match(await p.innerText('.choice'),/cart changes/)
   await p.getByText('Reject',{exact:true}).tap()
   await p.getByText('Confirm decision').waitFor()
   items[0].version++
   await p.evaluate(()=>refresh(true))
   assert.equal(await p.getByText('Confirm decision').count(),0)
   await p.getByText('Reject',{exact:true}).tap()
   await p.getByText('Back',{exact:true}).tap()
   await p.route('**/api/state',r=>r.abort())
   await p.evaluate(()=>refresh(true))
   await p.waitForSelector('#connBanner')
   await p.getByText('Reconnect to decide.').waitFor()
   await p.unroute('**/api/state')
   await p.tap('#connBanner')
   await p.getByText('Reject',{exact:true}).waitFor()
   await p.getByText('All tasks',{exact:false}).first().tap()
   await p.locator('.filters button').last().tap()
   assert.equal(await p.locator('.outcome').count(),1)
   await p.tap('#nav-triage')
   assert.deepEqual(errors,[])
   await p.close()
  }
  console.log('PASS phone Today, filters, decisions and return to sessions at four widths')
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exitCode=1})
