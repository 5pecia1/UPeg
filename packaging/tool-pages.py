#!/usr/bin/env python3
"""Render crawlable documents for all built-ins from the verified web catalog."""

import argparse
from html import escape
import json
from pathlib import Path
import re
from xml.etree import ElementTree as ET

ORIGIN = "https://upeg.5pecia1.dev"
HEX_PAGE = Path("tools/num/hex-to-decimal/index.html")
SOURCE_WEB = Path(__file__).resolve().parents[1] / "flutter_app/web"
DESCRIPTION_OVERRIDES = {
    "media.image_to_pdf": "Convert PNG or JPEG images to a PDF with one image per page.",
    "media.pdf_extract_images": "Extract embedded raster images from a PDF and download them as a ZIP file.",
    "media.pdf_to_images": "Render PDF pages as PNG images and download them as a ZIP file.",
    "media.pptx_extract_images": "Extract embedded images from a PowerPoint presentation and download them as a ZIP file.",
}
FLUTTER = """  <script src="upeg_public_catalog.js"></script>
  <script src="upeg_toolkit_loader.js"></script>
  <script src="flutter_bootstrap.js" async></script>"""


def document(title, description, body, *, path=None, tool_id=None, requires_host=False):
    metadata = (
        f'<link rel="canonical" href="{ORIGIN}{path}">' if path
        else '<meta name="robots" content="noindex">'
    )
    document_title = escape(f"{title} | upeg")
    if tool_id:
        metadata += f'\n  <meta name="upeg-document-title" content="{document_title}">'
        metadata += f'\n  <meta name="upeg-tool-id" content="{escape(tool_id)}">'
    if path == "/tools/":
        metadata += '\n  <meta name="upeg-tool-directory" content="true">'
    if requires_host:
        metadata += '\n  <meta name="upeg-requires-host" content="true">'
    script = f"\n{FLUTTER}" if path else ""
    entry_script = '\n  <script src="upeg_tool_entry.js"></script>' if tool_id else ""
    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <base href="/">
  <title>{document_title}</title>
  <meta name="description" content="{escape(description)}">
  {metadata}
  <link rel="icon" type="image/png" href="favicon.png">
  <link rel="manifest" href="manifest.json">
  <link rel="stylesheet" href="tool-pages.css">{entry_script}
</head>
<body>
  <main id="app-introduction">
{body}
  </main>{script}
</body>
</html>
"""


def tool_details(tool):
    sections = []
    for label, spec in (("Inputs", "input_spec"), ("Outputs", "output_spec")):
        fields = tool[spec]["fields"]
        if not fields:
            continue
        sections.extend([f"    <h2>{label}</h2>", "    <ul>"])
        for field in fields:
            name = escape(field["label"] or field["name"])
            description = field.get("description")
            detail = f" · {escape(description)}" if description else ""
            sections.append(f"      <li>{name}{detail}</li>")
        sections.append("    </ul>")
    return sections


def pages(catalog):
    urls = ["/", "/tools/"]
    directory = [
        '    <p><a href="/">Open UPeg</a></p>',
        "    <h1>UPeg tool directory</h1>",
    ]
    style = Path("tool-pages.css")
    entry_script = Path("upeg_tool_entry.js")
    assets = {asset: (SOURCE_WEB / asset).read_text(encoding="utf-8")
              for asset in (style, entry_script)}
    public_catalog = {}
    for toolkit in catalog["toolkits"]:
        toolkit_id = toolkit["id"]
        if not toolkit["tools"]:
            continue
        directory.extend([f"    <h2>{escape(toolkit_id)}</h2>", "    <ul>"])
        for tool in toolkit["tools"]:
            tool_id = tool["id"]
            local_id = tool["local_id"]
            if tool_id != f"{toolkit_id}.{local_id}":
                raise ValueError(f"tool ID and toolkit disagree for {tool_id!r}")
            segments = [part.replace("_", "-") for part in tool_id.split(".")]
            if any(not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", part) for part in segments):
                raise ValueError(f"unsafe URL slug for {tool_id!r}")
            page = Path("tools", *segments, "index.html")
            path = f"/{page.parent.as_posix()}/"
            if page in assets:
                raise ValueError(f"duplicate tool URL {path}")
            urls.append(path)
            title = tool["display_label"] or local_id.replace("_", " ").capitalize()
            description = tool["description"] or DESCRIPTION_OVERRIDES.get(tool_id, title)
            requires_host = toolkit["requires_host"] or "Pwa" not in tool["surfaces"]
            public_catalog[tool_id] = {"path": path, "title": title, "description": description, "requiresHost": requires_host}
            if page == HEX_PAGE:
                title = "Hex to Decimal Converter"
                public_catalog[tool_id]["title"] = title
                assets[page] = (SOURCE_WEB / HEX_PAGE).read_text(encoding="utf-8")
            else:
                body = [
                    '    <p><a href="/tools/">All tools</a></p>',
                    f"    <h1>{escape(title)}</h1>",
                    f"    <p>{escape(description)}</p>",
                ]
                if requires_host:
                    body.append(
                        '    <p>This tool requires an installed UPeg host. '
                        '<a href="https://github.com/5pecia1/UPeg/releases">Get UPeg</a>.</p>'
                    )
                else:
                    body.append("    <noscript><p>Enable JavaScript to open this tool.</p></noscript>")
                body.extend(tool_details(tool))
                assets[page] = document(
                    title, description, "\n".join(body), path=path, tool_id=tool_id,
                    requires_host=requires_host,
                )
            directory.append(f'      <li><a href="{path}" data-tool-id="{escape(tool_id)}">{escape(title)}</a></li>')
        directory.append("    </ul>")
    payload = json.dumps(public_catalog, ensure_ascii=True, separators=(",", ":")).replace("<", "\\u003c")
    assets[Path("upeg_public_catalog.js")] = (
        "const upegCatalog = document.createElement('meta');\n"
        "upegCatalog.name = 'upeg-public-catalog';\n"
        f"upegCatalog.content = JSON.stringify({payload});\n"
        "document.head.appendChild(upegCatalog);\n"
    )
    if HEX_PAGE not in assets:
        raise ValueError("catalog is missing the Hex to Decimal tool")
    assets[Path("tools/index.html")] = document(
        "Tool directory",
        "Browse UPeg's built-in converters, formatters, file utilities, and other tools.",
        "\n".join(directory),
        path="/tools/",
    )
    assets[Path("tools/404.html")] = document(
        "Tool not found",
        "This UPeg tool page could not be found.",
        '    <h1>Tool not found</h1>\n    <p><a href="/tools/">Browse all tools</a></p>',
    )
    sitemap = ET.Element("urlset", xmlns="http://www.sitemaps.org/schemas/sitemap/0.9")
    for path in urls:
        ET.SubElement(ET.SubElement(sitemap, "url"), "loc").text = f"{ORIGIN}{path}"
    ET.indent(sitemap)
    assets[Path("sitemap.xml")] = ET.tostring(sitemap, encoding="unicode", xml_declaration=True) + "\n"
    assets[Path("robots.txt")] = f"User-agent: *\nAllow: /\nSitemap: {ORIGIN}/sitemap.xml\n"
    return assets


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("web_root", type=Path)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    root = args.web_root
    catalog = json.loads((root / "toolkits/catalog.json").read_text(encoding="utf-8"))
    assets = pages(catalog)
    existing = {path.relative_to(root) for path in (root / "tools").rglob("index.html")}
    for relative in sorted(existing - assets.keys()):
        path = root / relative
        if args.check or '<meta name="upeg-tool-id"' not in path.read_text(encoding="utf-8"):
            raise SystemExit(f"Unexpected tool page: {path}")
        path.unlink()
    for relative, content in assets.items():
        path = root / relative
        if args.check:
            if not path.is_file() or path.read_text(encoding="utf-8") != content:
                raise SystemExit(f"Missing or stale tool page asset: {path}")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8")


if __name__ == "__main__":
    main()
