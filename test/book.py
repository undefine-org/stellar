"""Check the offline edition in a disposable Chromium profile."""
from pathlib import Path
import subprocess
import tempfile
import sys

book = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parents[1] / "research/2612-stellar-together.html"
checks = """
<script>
const check=(expect)=>{if(!get('report').textContent.includes(expect)) throw Error(expect)};
check("Short by 6.");
buttons[1].click();check("6 to spare.");
buttons[2].click();check("9 to spare.");
get('extra').click();check("16 seats.");check("8 to spare.");
buttons[0].click();check("Short by 7.");
if(document.documentElement.scrollWidth>innerWidth)throw Error("overflow")
document.title='BOOK-OK'
</script>
"""
with tempfile.TemporaryDirectory() as tmp:
    page = Path(tmp) / "book.html"
    page.write_text(book.read_text().replace("</article>", checks + "</article>"))
    for width in (390, 1200):
        html = subprocess.check_output(["chromium", "--headless", "--disable-gpu",
            "--disable-background-networking", f"--user-data-dir={tmp}/profile",
            f"--window-size={width},900", "--dump-dom", page.as_uri()], text=True, timeout=30)
        assert "<title>BOOK-OK</title>" in html
        print(f"Passed interactive seating choices at width {width}")
