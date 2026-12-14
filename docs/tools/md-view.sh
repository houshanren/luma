#!/usr/bin/env bash
# 把 Markdown 渲染成单文件 HTML，并用默认浏览器打开。
#
# 为什么不用现成的 Markdown 查看器：文档里的图是 ```svg 代码块，
# Obsidian / Typora / VS Code 预览都只会把它当源码显示。这里先把它替换成
# 真正的内联 <svg>，再交给浏览器画。
#
# 用法：
#   docs/tools/md-view.sh <文档.md> [输出.html]
#
# 首次运行会在 ~/.cache/mdview 建一个 venv 并装 python-markdown，之后离线可用。
set -euo pipefail

src="${1:?用法: md-view.sh <文档.md> [输出.html]}"
[ -f "$src" ] || { echo "找不到文件: $src" >&2; exit 1; }
out="${2:-/tmp/$(basename "${src%.*}").html}"

venv="${MDVIEW_VENV:-$HOME/.cache/mdview/venv}"
if [ ! -x "$venv/bin/python" ]; then
  echo "首次运行：正在准备渲染环境（${venv}）…"
  python3 -m venv "$venv"
  "$venv/bin/pip" install --quiet markdown
fi

"$venv/bin/python" - "$src" "$out" <<'PY'
import pathlib, re, subprocess, sys
import markdown

src = pathlib.Path(sys.argv[1])
out = pathlib.Path(sys.argv[2])
text = src.read_text(encoding="utf-8")

# ```svg 代码块 -> 内联 SVG，浏览器直接画。用 div 包一层，
# 免得被 Markdown 当成行内内容塞进 <p> 里（那样浏览器会自己补闭合，结构会乱）。
text = re.sub(
    r"^```svg[ \t]*\r?\n(.*?)\r?\n```[ \t]*$",
    lambda m: "<div class=\"figure\">\n" + m.group(1) + "\n</div>",
    text,
    flags=re.S | re.M,
)

body = markdown.markdown(
    text,
    extensions=["tables", "fenced_code", "toc", "sane_lists", "attr_list"],
)

template = """<!doctype html>
<html lang="zh-CN"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{title}</title>
<style>
:root {{ color-scheme: light dark; }}
body {{ max-width: 960px; margin: 0 auto; padding: 40px 24px 80px;
  font: 15px/1.75 -apple-system, "PingFang SC", "Helvetica Neue", Arial, sans-serif;
  color: #1f2328; background: #fff; }}
h1, h2, h3, h4 {{ line-height: 1.35; margin: 1.8em 0 .6em; }}
h1 {{ font-size: 26px; border-bottom: 1px solid #e5e7eb; padding-bottom: .4em; }}
h2 {{ font-size: 21px; border-bottom: 1px solid #eef0f3; padding-bottom: .3em; }}
h3 {{ font-size: 17px; }}
p, li {{ color: #24292f; }}
code {{ background: #f6f8fa; padding: .15em .35em; border-radius: 4px; font-size: .9em; }}
pre {{ background: #f6f8fa; padding: 12px 14px; border-radius: 8px; overflow: auto; }}
pre code {{ background: none; padding: 0; }}
table {{ border-collapse: collapse; width: 100%; margin: 1em 0; font-size: 14px; }}
th, td {{ border: 1px solid #e5e7eb; padding: 7px 10px; text-align: left; vertical-align: top; }}
th {{ background: #f6f8fa; font-weight: 600; }}
blockquote {{ margin: 1em 0; padding: .2em 1em; border-left: 3px solid #d0d7de;
  color: #57606a; background: #fafbfc; }}
svg {{ display: block; max-width: 100%; height: auto; margin: 1.2em auto; }}
hr {{ border: 0; border-top: 1px solid #e5e7eb; margin: 2em 0; }}
@media (prefers-color-scheme: dark) {{
  body {{ color: #e6edf3; background: #0d1117; }}
  h1, h2 {{ border-color: #21262d; }}
  p, li {{ color: #c9d1d9; }}
  code, pre, th {{ background: #161b22; }}
  th, td {{ border-color: #30363d; }}
  blockquote {{ border-color: #30363d; color: #8b949e; background: #11161c; }}
  hr {{ border-color: #21262d; }}
}}
</style></head><body>
{body}
</body></html>
"""

out.write_text(template.format(title=src.stem, body=body), encoding="utf-8")
subprocess.run(["open", str(out)], check=False)
print(f"已生成并打开：{out}")
PY