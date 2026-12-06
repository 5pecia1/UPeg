#!/usr/bin/env bash
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/pages-static.sh"
WORK="$(mktemp -d)"
trap 'rm -rf -- "$WORK"' EXIT
ROOT="$WORK/web"
mkdir -p "$ROOT/toolkits/sample/1.2.3"
cp "$HERE/../flutter_app/web/index.html" "$ROOT/index.html"
printf 'export default function init() {}\n' > "$ROOT/toolkits/sample/1.2.3/upeg_toolkit_sample.js"
printf '\0asmtest' > "$ROOT/toolkits/sample/1.2.3/upeg_toolkit_sample_bg.wasm"

js="$ROOT/toolkits/sample/1.2.3/upeg_toolkit_sample.js"
wasm="$ROOT/toolkits/sample/1.2.3/upeg_toolkit_sample_bg.wasm"
js_size="$(wc -c < "$js" | tr -d '[:space:]')"
wasm_size="$(wc -c < "$wasm" | tr -d '[:space:]')"
js_hash="$(sha256sum "$js" | awk '{print $1}')"
wasm_hash="$(sha256sum "$wasm" | awk '{print $1}')"

jq -n \
  --slurpfile metadata "$HERE/../upeg-toolkit-catalog/src/metadata.snapshot.json" \
  --arg js_hash "$js_hash" --argjson js_size "$js_size" \
  --arg wasm_hash "$wasm_hash" --argjson wasm_size "$wasm_size" \
  '{schema_version:1, app_version:"1.2.3", abi_digest:("a" * 64), catalog_digest:("b" * 64), toolkits:([{id:"sample", version:"1.2.3", tools:[], web:{js:"/toolkits/sample/1.2.3/upeg_toolkit_sample.js", js_sha256:$js_hash, js_size:$js_size, wasm:"/toolkits/sample/1.2.3/upeg_toolkit_sample_bg.wasm", sha256:$wasm_hash, size:$wasm_size}, native:{}, requires_host:false}] + ($metadata[0].toolkits | map(. + {version:"1.2.3", web:null, native:{}, requires_host:(.id == "eth")})))}' \
  > "$ROOT/toolkits/catalog.json"

if "$SCRIPT" prepare "$ROOT" 1.2.3 >/dev/null 2>&1; then
  printf 'expected missing generated pages to fail
' >&2
  exit 1
fi
python3 "$HERE/tool-pages.py" "$ROOT"

"$SCRIPT" prepare "$ROOT" 1.2.3 >/dev/null
grep -q 'Cross-Origin-Embedder-Policy: require-corp' "$ROOT/_headers"
grep -q 'Content-Type: application/wasm' "$ROOT/_headers"
grep -qFx '/tools/*' "$ROOT/_headers"
test "$(grep -Fc 'Cross-Origin-Resource-Policy: same-origin' "$ROOT/_headers")" -eq 1
test ! -e "$ROOT/_redirects"
test ! -e "$ROOT/404.html"
grep -Fq 'href="/tools/"' "$ROOT/index.html"
grep -Fq '<title>Hex to Decimal Converter | upeg</title>' "$ROOT/tools/num/hex-to-decimal/index.html"
grep -Fq '<code>0xff</code> converts to <code>255</code>' "$ROOT/tools/num/hex-to-decimal/index.html"
grep -Fq 'requires an installed UPeg host' "$ROOT/tools/eth/gas/index.html"
grep -Fq '<meta name="upeg-requires-host" content="true">' "$ROOT/tools/eth/gas/index.html"
grep -Fq 'Render PDF pages as PNG' "$ROOT/tools/media/pdf-to-images/index.html"
grep -Fq 'requires an installed UPeg host' "$ROOT/tools/media/file-metadata/index.html"
grep -Fq 'Tool not found' "$ROOT/tools/404.html"
grep -Fxq 'Sitemap: https://upeg.5pecia1.dev/sitemap.xml' "$ROOT/robots.txt"

python3 - "$ROOT" <<'PYTHON'
import json
from pathlib import Path
import sys
from xml.etree import ElementTree

root = Path(sys.argv[1])
origin = "https://upeg.5pecia1.dev"
catalog = json.loads((root / "toolkits/catalog.json").read_text())
sitemap = ElementTree.parse(root / "sitemap.xml")
urls = [loc.text for loc in sitemap.findall("{*}url/{*}loc")]
expected = {f"{origin}/", f"{origin}/tools/"}
directory = (root / "tools/index.html").read_text()
script = (root / "upeg_public_catalog.js").read_text()
entries = json.loads(script.split("JSON.stringify(", 1)[1].split(");", 1)[0])
assert 'upeg_public_catalog.js' in (root / "index.html").read_text()
assert 'upeg_public_catalog.js' in directory
assert 'flutter_bootstrap.js' in directory
assert '<meta name="upeg-tool-directory" content="true">' in directory
for toolkit in catalog["toolkits"]:
    for tool in toolkit.get("tools", []):
        tool_id = tool["id"]
        slug = tool_id.replace("_", "-").replace(".", "/")
        route = f"/tools/{slug}/"
        expected.add(f"{origin}{route}")
        assert entries[tool_id]["path"] == route
        assert entries[tool_id]["title"]
        assert entries[tool_id]["description"]
        assert entries[tool_id]["requiresHost"] == (toolkit["requires_host"] or "Pwa" not in tool["surfaces"])
        assert f'href="{route}" data-tool-id="{tool_id}"' in directory
        assert f'href="{route}"' in directory, tool_id
        html = (root / route.strip("/") / "index.html").read_text()
        assert f'<link rel="canonical" href="{origin}{route}">' in html, tool_id
        assert f'<meta name="upeg-tool-id" content="{tool_id}">' in html, tool_id
        assert '<script src="flutter_bootstrap.js" async></script>' in html, tool_id
        assert '<meta name="upeg-document-title" content="' in html, tool_id
        assert '<link rel="stylesheet" href="tool-pages.css">' in html, tool_id
        assert 'id="app-introduction"' in html, tool_id
        assert 'upeg-tool-runner' not in html, tool_id
assert len(entries) == len(expected) - 2
assert len(urls) == len(expected) and set(urls) == expected
PYTHON

rm "$ROOT/tools/num/hex-to-decimal/index.html"
if "$SCRIPT" prepare "$ROOT" 1.2.3 >/dev/null 2>&1; then
  printf 'expected missing tool page to fail
' >&2
  exit 1
fi
python3 "$HERE/tool-pages.py" "$ROOT"

printf '/* /index.html 200\n' > "$ROOT/_redirects"
if "$SCRIPT" prepare "$ROOT" 1.2.3 >/dev/null 2>&1; then
  printf 'expected _redirects to fail\n' >&2
  exit 1
fi
rm "$ROOT/_redirects"

printf '<!doctype html>\n' > "$ROOT/404.html"
if "$SCRIPT" prepare "$ROOT" 1.2.3 >/dev/null 2>&1; then
  printf 'expected 404.html to fail\n' >&2
  exit 1
fi
rm "$ROOT/404.html"

printf 'changed\n' >> "$js"
if "$SCRIPT" prepare "$ROOT" 1.2.3 >/dev/null 2>&1; then
  printf 'expected changed JS digest to fail\n' >&2
  exit 1
fi

printf 'export { value } from "./helper.js";\n' > "$js"
js_size="$(wc -c < "$js" | tr -d '[:space:]')"
js_hash="$(sha256sum "$js" | awk '{print $1}')"
jq --arg js_hash "$js_hash" --argjson js_size "$js_size" \
  '.toolkits[0].web.js_sha256 = $js_hash | .toolkits[0].web.js_size = $js_size' \
  "$ROOT/toolkits/catalog.json" > "$ROOT/toolkits/catalog.next.json"
mv "$ROOT/toolkits/catalog.next.json" "$ROOT/toolkits/catalog.json"
if "$SCRIPT" prepare "$ROOT" 1.2.3 >/dev/null 2>&1; then
  printf 'expected relative JS import to fail\n' >&2
  exit 1
fi

printf 'pages static packaging tests passed\n'
