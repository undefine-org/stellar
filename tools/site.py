"""Build the GitHub Pages edition from the tested offline book."""
from pathlib import Path
import sys

root = Path(__file__).resolve().parents[1]
out = Path(sys.argv[1])
out.mkdir(exist_ok=True)
repo = 'https://github.com/undefine-org/stellar'
html = (root / 'research/2612-stellar-together.html').read_text()
for link in ('../JOBS.md', '../README.md', '2612-stellar-plan.ec.org', '2612-the-life-of-a-run.ec.org'):
    path = (root/'research'/link).resolve().relative_to(root)
    assert (root/path).exists()
    html = html.replace(f'href="{link}"', f'href="{repo}/blob/main/{path}"')
html = html.replace('</header>', f'''<p><a href="#take-a-turn">Run the tour</a> · <a href="{repo}/releases">Releases</a> · <a href="{repo}">Source</a></p></header>''')
html = html.replace('On a Linux computer with Nix and this project, open the project folder in a terminal and enter this line instead.', 'On x86-64 Linux with Nix flakes enabled, enter this line in a terminal.')
html = html.replace(' run .#stellar ', ' run github:undefine-org/stellar/v0.1.0#stellar ')
assert 'github:undefine-org/stellar/v0.1.0#stellar' in html
(out/'index.html').write_text(html)
(out/'.nojekyll').touch()
