#!/usr/bin/env bash
# Build a self-contained reading edition. Pandoc converts the executable Org.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
pandoc -f org -t html5 --wrap=none research/2612-stellar-together.ec.org >"$tmp/body"
grep -q '^<h1 id="take-a-turn"' "$tmp/body"
{
cat <<'HTML'
<!doctype html>
<html lang="en"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>A seat for everyone · Stellar</title>
<style>
:root{color-scheme:light;--ink:#142c3a;--sea:#075e5b;--paper:#fcfaf5}
*{box-sizing:border-box}
body{margin:0;color:var(--ink);background:var(--paper);font:20px/1.6 Georgia,serif}
header,article{max-width:760px;margin:auto;padding:0 24px}
header{padding-top:60px;padding-bottom:2em;border-bottom:1px solid #c4ccc8}
header div,.tag{font:bold 12px system-ui;letter-spacing:.15em;text-transform:uppercase}
header h1{font-size:clamp(48px,8vw,84px);line-height:1;letter-spacing:-.05em;margin:.4em 0}
header p{max-width:29em;margin:0;color:var(--sea)}
article{padding-bottom:5em;counter-reset:section}
article h1{font:650 clamp(26px,4vw,36px)/1.13 system-ui;letter-spacing:-.03em;margin:2em 0 .6em}
article h1:before{counter-increment:section;content:counter(section,decimal-leading-zero);display:block;font:14px monospace;color:var(--sea);margin-bottom:9px}
a{color:var(--sea)}code{font-size:.8em;overflow-wrap:anywhere}pre{padding:18px;background:#edf0ea;overflow:auto;font:17px/1.4 monospace}
table{width:100%;border-collapse:collapse;font:16px/1.5 system-ui;table-layout:fixed;overflow-wrap:anywhere}
td,th{padding:9px;text-align:left;border-bottom:1px solid #c4ccc8}
section{background:#132f39;color:white;padding:clamp(16px,4vw,32px);margin:2em 0;border-radius:16px;font:16px/1.5 system-ui}
section .tag{color:#94e2cb}
section h2{margin:.4em 0 1em;font-size:24px;line-height:1.2}
#places{display:grid;grid-template-columns:repeat(6,1fr);gap:6px;width:min(100%,286px);margin:20px auto}
#places i{height:17px;border:1px solid #8aa6ab;border-radius:5px 5px 2px 2px}
#places i:nth-child(6n+3){margin-right:6px}
i.taken{background:#94e2cb;border-color:#94e2cb!important}
i.missing{background:repeating-linear-gradient(-45deg,#ffad81 0 2px,transparent 2px 6px);border-color:#ffad81!important}
button{font:600 15px system-ui;color:inherit;background:transparent;border:1px solid #91acae;border-radius:8px;padding:12px;cursor:pointer}
button:hover,button[aria-pressed=true]{background:#94e2cb;color:#102a35}
button:focus-visible{outline:3px solid #ffc9a9;outline-offset:3px}
nav{display:flex;gap:8px;flex-wrap:wrap}
output{display:block;margin:1em 0}
small{display:block;margin-top:16px;color:#bdd2d6}
#source{color:#94e2cb;font:14px/1.5 monospace;white-space:pre-wrap}
details{border-top:1px solid #637f87;padding-top:12px;margin-top:20px}
summary{cursor:pointer}
@media print{nav,button{display:none}section{break-inside:avoid;color:black;background:white}}
</style>
<header><div>✧ &nbsp; Stellar &nbsp; / &nbsp; December 2026</div>
<h1>A seat for everyone</h1>
<p>The programmable environment in which people and agents work together</p></header>
<article>
HTML
sed '/^<h1 id="take-a-turn"/,$d' "$tmp/body"
cat <<'HTML'
<section aria-label="Interactive workshop">
<div class="tag">Try it here · offline</div>
<h2>Which plan would you choose?</h2>
<nav aria-label="Seating plans">
<button data-seats="24" data-groups="1" aria-pressed="true">First plan</button>
<button data-seats="36" data-groups="1">Larger room</button>
<button data-seats="24" data-groups="2">Two groups</button>
</nav>
<div id="places" aria-hidden="true"></div>
<div aria-live="polite"><output id="report"></output></div>
<label><input type="checkbox" id="extra"> One more person signs up</label>
<details open><summary>What changed on the page?</summary>
<p id="source"></p><p>Original report · 30 people, 24 seats, short by 6.</p></details>
<small>This browser exercise models the count locally. Run the terminal exercise below to produce actual Stellar reports.</small>
</section>
<script>
const get=id=>document.getElementById(id),buttons=[...document.querySelectorAll('nav button')];
let active=buttons[0];
function draw(){
 const people=get('extra').checked?31:30, seats=+active.dataset.seats, groups=+active.dataset.groups;
 const need=Math.ceil(people/groups), spare=seats-need;
 for(const b of buttons) b.setAttribute('aria-pressed',String(b===active));
 get('places').replaceChildren(...Array.from({length:Math.max(seats,need)},(_,i)=>{
  const chair=document.createElement('i');
  chair.className=i>=seats?'missing':i<need?'taken':'';
  return chair;
 }));
 get('report').textContent=people+' people in '+groups+(groups===1?' group. ':' groups. ')+
 'The largest group needs '+need+' seats. '+seats+' seats available. '+
 (spare<0?'Short by '+(-spare)+'.':'Everyone fits with '+spare+' to spare.');
 get('source').textContent=':PEOPLE: '+people+'\n:SEATS: '+seats+'\n:GROUPS: '+groups;
}
for(const button of buttons) button.onclick=()=>{active=button;draw()};
get('extra').onchange=draw;
draw();
</script>
HTML
sed -n '/^<h1 id="take-a-turn"/,$p' "$tmp/body"
echo '</article></html>'
} >"$tmp/book"
mv "$tmp/book" research/2612-stellar-together.html
