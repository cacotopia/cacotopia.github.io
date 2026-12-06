#!/usr/bin/env python3
"""Generate a single-file static landing page (index.html) from charts/index.yaml.

Stdlib-only so it runs on a fresh GitHub runner without any pip installs.
Output is deterministic: identical index.yaml in => byte-identical index.html out,
which keeps the --check drift test stable in CI.

Usage:
  python3 scripts/generate_index_html.py          # write index.html
  python3 scripts/generate_index_html.py --check  # fail if index.html is stale
"""
from __future__ import annotations

import html
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
INDEX_YAML = ROOT / "charts" / "index.yaml"
OUT_HTML = ROOT / "index.html"
REPO_URL = "https://github.com/cacotopia/cacotopia.github.io"
HELM_REPO_URL = "https://cacotopia.github.io/charts/"


def parse_index(path: Path) -> tuple[dict[str, list[dict]], str | None]:
    """Parse the subset of YAML used by helm's generated index.yaml.

    Structure is fixed by `helm repo index`: two-space chart keys under
    `entries:`, version blocks as list items at four spaces, scalar keys
    at four spaces, simple list items (urls/sources/...) at four-space dash.
    Nested blocks (dependencies, maintainers, keywords) are ignored.
    """
    charts: dict[str, list[dict]] = {}
    generated: str | None = None
    current_chart: str | None = None
    current_ver: dict | None = None
    pending_list: str | None = None
    in_entries = False

    for raw in path.read_text(encoding="utf-8").splitlines():
        if raw.startswith("entries:"):
            in_entries = True
            continue
        if not in_entries:
            m = re.match(r"^generated:\s*(.+)$", raw)
            if m:
                generated = m.group(1).strip().strip('"')
            continue
        # Back at column 0 (e.g. `generated:`) means the entries block ended.
        if raw and not raw[0].isspace():
            break

        m = re.match(r"^  ([A-Za-z0-9_.-]+):\s*$", raw)
        if m:
            current_chart = m.group(1)
            charts.setdefault(current_chart, [])
            current_ver = None
            pending_list = None
            continue

        m = re.match(r"^  - (.*)$", raw)
        if m and current_chart is not None:
            current_ver = {}
            charts[current_chart].append(current_ver)
            pending_list = None
            rest = m.group(1)
            kv = re.match(r"^(\w+):\s*(.*)$", rest)
            if kv and kv.group(2):
                current_ver[kv.group(1)] = kv.group(2).strip().strip('"')
            continue

        if current_ver is None:
            continue

        m = re.match(r"^    - (\S.*)$", raw)
        if m:
            if pending_list:
                current_ver.setdefault(pending_list, []).append(m.group(1).strip().strip('"'))
            continue

        m = re.match(r"^    (\w+):\s*(.*)$", raw)
        if m:
            key, value = m.group(1), m.group(2).strip()
            if value:
                current_ver[key] = value.strip('"')
                pending_list = None
            else:
                pending_list = key
                current_ver.setdefault(key, [])

    return charts, generated


def esc(value: str | None) -> str:
    return html.escape(value or "", quote=True)


def render(charts: dict[str, list[dict]], generated: str | None) -> str:
    total_versions = sum(len(v) for v in charts.values())
    rows: list[str] = []
    for name in sorted(charts):
        versions = charts[name]
        latest = versions[0]
        description = esc(latest.get("description"))
        home = latest.get("home") or (latest.get("sources") or [None])[0]
        title = f'<a href="{esc(home)}" target="_blank" rel="noopener">{esc(name)}</a>' if home else esc(name)

        version_items = []
        for ver in versions:
            url = (ver.get("urls") or [""])[0]
            created = (ver.get("created") or "")[:10]
            app = esc(ver.get("appVersion"))
            app_part = f' <span class="muted">· app {app}</span>' if app else ""
            link = f'<a href="{esc(url)}">{esc(ver.get("version"))}</a>' if url else esc(ver.get("version"))
            version_items.append(
                f'<li>{link}{app_part} <span class="muted">{esc(created)}</span></li>'
            )
        rows.append(
            "      <tr class=\"chart-row\" data-name=\"" + esc(name.lower()) + "\" data-desc=\""
            + description.lower() + "\">\n"
            f"        <td><div class=\"chart-name\">{title}</div>"
            f"<div class=\"chart-desc muted\">{description}</div>"
            f"<details class=\"versions\"><summary>{len(versions)} version(s)</summary>"
            f"<ul>{''.join(version_items)}</ul></details></td>\n"
            f"        <td><code>{esc(latest.get('version'))}</code></td>\n"
            f"        <td><code>{esc(latest.get('appVersion'))}</code></td>\n"
            "      </tr>"
        )

    generated_note = (
        f'<p class="muted">Index generated {esc(generated)} · '
        f"{len(charts)} charts / {total_versions} versions</p>"
        if generated
        else f'<p class="muted">{len(charts)} charts / {total_versions} versions</p>'
    )

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>cacotopia Helm charts</title>
  <style>
    :root {{
      --bg: #ffffff; --fg: #1f2328; --muted: #656d76; --border: #d0d7de;
      --accent: #0969da; --code-bg: #f6f8fa; --hover: #f6f8fa;
    }}
    @media (prefers-color-scheme: dark) {{
      :root {{
        --bg: #0d1117; --fg: #e6edf3; --muted: #8b949e; --border: #30363d;
        --accent: #58a6ff; --code-bg: #161b22; --hover: #161b22;
      }}
    }}
    * {{ box-sizing: border-box; }}
    body {{
      margin: 0; padding: 2rem 1.25rem 4rem; background: var(--bg); color: var(--fg);
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", "PingFang SC",
        "Hiragino Sans GB", "Microsoft YaHei", sans-serif; line-height: 1.55;
    }}
    main {{ max-width: 68rem; margin: 0 auto; }}
    h1 {{ margin: 0 0 .35rem; font-size: 1.9rem; }}
    h2 {{ margin: 2.2rem 0 .8rem; font-size: 1.25rem; }}
    a {{ color: var(--accent); text-decoration: none; }}
    a:hover {{ text-decoration: underline; }}
    code, pre {{
      font-family: ui-monospace, SFMono-Regular, Consolas, "Liberation Mono", monospace;
      background: var(--code-bg); border-radius: 6px;
    }}
    pre {{ padding: 1rem 1.1rem; overflow-x: auto; border: 1px solid var(--border); }}
    .muted {{ color: var(--muted); font-size: .92em; }}
    #filter {{
      width: 100%; max-width: 26rem; padding: .55rem .8rem; margin: .4rem 0 1rem;
      border: 1px solid var(--border); border-radius: 8px; background: var(--bg);
      color: var(--fg); font-size: 1rem;
    }}
    table {{ width: 100%; border-collapse: collapse; }}
    th, td {{ text-align: left; padding: .65rem .8rem; border-bottom: 1px solid var(--border); vertical-align: top; }}
    th {{ font-size: .85rem; text-transform: uppercase; letter-spacing: .04em; color: var(--muted); }}
    tbody tr:hover {{ background: var(--hover); }}
    .chart-name {{ font-weight: 600; }}
    .chart-desc {{ margin: .15rem 0 .35rem; max-width: 44rem; }}
    .versions summary {{ cursor: pointer; color: var(--accent); font-size: .88em; }}
    .versions ul {{ margin: .5rem 0 .25rem; padding-left: 1.2rem; }}
    .versions li {{ margin: .2rem 0; font-size: .92em; }}
    footer {{ margin-top: 3rem; padding-top: 1rem; border-top: 1px solid var(--border); }}
  </style>
</head>
<body>
<main>
  <h1>cacotopia Helm charts</h1>
  <p class="muted">Helm charts for Kubernetes, hosted on GitHub Pages.</p>

  <h2>Install</h2>
  <pre><code>helm repo add cacotopia {HELM_REPO_URL}
helm repo update
helm search repo cacotopia
helm install my-release cacotopia/&lt;chart-name&gt;</code></pre>

  <h2>Charts</h2>
  <input id="filter" type="search" placeholder="Filter by chart name or description…"
         aria-label="Filter charts" autocomplete="off">
  <table>
    <thead>
      <tr><th>Chart</th><th>Latest version</th><th>App version</th></tr>
    </thead>
    <tbody>
{chr(10).join(rows)}
    </tbody>
  </table>
  <p id="no-results" class="muted" hidden>No charts match the filter.</p>

  <footer>
    {generated_note}
    <p class="muted">Source: <a href="{REPO_URL}">{REPO_URL}</a> ·
      Index: <a href="{HELM_REPO_URL}index.yaml">index.yaml</a></p>
  </footer>
</main>
<script>
  const input = document.getElementById('filter');
  const rows = Array.from(document.querySelectorAll('.chart-row'));
  const noResults = document.getElementById('no-results');
  input.addEventListener('input', () => {{
    const q = input.value.trim().toLowerCase();
    let visible = 0;
    for (const row of rows) {{
      const match = !q || row.dataset.name.includes(q) || row.dataset.desc.includes(q);
      row.hidden = !match;
      if (match) visible++;
    }}
    noResults.hidden = visible !== 0;
  }});
</script>
</body>
</html>
"""


def main() -> int:
    charts, generated = parse_index(INDEX_YAML)
    if not charts:
        print(f"error: no chart entries parsed from {INDEX_YAML}", file=sys.stderr)
        return 2
    rendered = render(charts, generated)

    if "--check" in sys.argv[1:]:
        current = OUT_HTML.read_text(encoding="utf-8") if OUT_HTML.exists() else ""
        if current != rendered:
            print(
                f"error: {OUT_HTML.name} is out of date with {INDEX_YAML.relative_to(ROOT)}.\n"
                f"       Run: python3 scripts/generate_index_html.py",
                file=sys.stderr,
            )
            return 1
        print(f"{OUT_HTML.name} is up to date ({len(charts)} charts).")
        return 0

    OUT_HTML.write_text(rendered, encoding="utf-8", newline="\n")
    total_versions = sum(len(v) for v in charts.values())
    print(f"wrote {OUT_HTML.relative_to(ROOT)} ({len(charts)} charts, {total_versions} versions)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
