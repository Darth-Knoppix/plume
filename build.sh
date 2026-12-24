#!/bin/sh
set -eu
cd "$(dirname "$0")"
blood build plume.step --target wasm32-unknown-unknown --emit cdylib -o plume.wasm
python3 - <<'PY'
from pathlib import Path
from base64 import b64encode
html = Path('page.html').read_text()
html = html.replace('WASM_DATA', b64encode(Path('plume.wasm').read_bytes()).decode())
html = html.replace('NOISE_DATA', b64encode(Path('blue-noise.r8').read_bytes()).decode())
for part in ('solver','fallback','webgpu','render'):
    html = html.replace('/*'+part.upper()+'*/', Path(part+'.js').read_text())
html = html.replace('/*WGSL*/',Path('plume.wgsl').read_text())
Path('index.html').write_text(html)
PY
