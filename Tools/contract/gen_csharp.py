#!/usr/bin/env python3
"""从 Swift 契约生成 C#（WinUI 3）DTO。

真源与 Kotlin 相同：`Sources/LumaDomain/RemoteContract/*.swift` 中带 `// @wire`
标记的 `struct` 与 `String` 原始值 `enum`。Windows 端不手写第二份 DTO。

解析规则完全复用 `gen_kotlin.py`，避免两个生成器对 Swift 子集的理解出现分歧。

用法：
    python3 Tools/contract/gen_csharp.py            # 生成/覆盖
    python3 Tools/contract/gen_csharp.py --check    # 只校验是否与生成物一致
"""

from __future__ import annotations

import argparse
import pathlib
import re
import sys

from gen_kotlin import ContractError, ROOT, SOURCE_DIR, parse_file

OUTPUT = ROOT / "Generated" / "Contract" / "csharp" / "LumaContract.cs"
CSHARP_NAMESPACE = "Luma.Contract"

# Swift 标量 -> (C# 类型, 是否引用类型)
SCALARS = {
    "String": ("string", True),
    "Int": ("int", False),
    "Int64": ("long", False),
    "Double": ("double", False),
    "Float": ("float", False),
    "Bool": ("bool", False),
}


def csharp_type(swift: str, kinds: dict[str, str]) -> tuple[str, bool]:
    """返回 (C# 类型, 是否引用类型)。"""
    text = swift.strip()
    nullable = text.endswith("?")
    if nullable:
        text = text[:-1].strip()

    array = text.startswith("[") and text.endswith("]")
    # `[String: Int]` 这类字典要先于数组判断：两者都以 [] 包起来。
    dictionary = re.fullmatch(r"\[([^\[\]]+):\s*([^\[\]]+)\]", text)
    if dictionary:
        key, _ = csharp_type(dictionary.group(1), kinds)
        value, _ = csharp_type(dictionary.group(2), kinds)
        base, is_ref = f"Dictionary<{key}, {value}>", True
    elif array:
        inner, _ = csharp_type(text[1:-1], kinds)
        base, is_ref = f"List<{inner}>", True
    elif text in SCALARS:
        base, is_ref = SCALARS[text]
    elif text in kinds:
        base = text
        is_ref = kinds[text] == "struct"
    elif text.replace(".", "").isalnum() or text.startswith("LumaDomain."):
        base, is_ref = text.split(".")[-1], True
    else:
        raise ContractError(f"不支持的属性类型：{swift}")

    return base + ("?" if nullable else ""), is_ref


def pascal(name: str) -> str:
    return name[:1].upper() + name[1:]


def render(declarations: list[tuple[str, str, list]]) -> str:
    kinds = {name: kind for kind, name, _ in declarations}
    chunks = [
        "// 由 Tools/contract/gen_csharp.py 生成，请勿手改。",
        "// 源文件：Sources/LumaDomain/RemoteContract/*.swift",
        "#nullable enable",
        "",
        "using System.Collections.Generic;",
        "using System.Text.Json.Serialization;",
        "",
        f"namespace {CSHARP_NAMESPACE};",
        "",
    ]
    for kind, name, members in declarations:
        if kind == "enum":
            chunks.append(f"[JsonConverter(typeof(JsonStringEnumConverter<{name}>))]")
            chunks.append(f"public enum {name}")
            chunks.append("{")
            for case in members:
                chunks.append(f'    [JsonStringEnumMemberName("{case}")]')
                chunks.append(f"    {pascal(case)},")
            chunks.append("}")
        else:
            chunks.append(f"public sealed record {name}")
            chunks.append("{")
            for field, swift_type in members:
                cs_type, is_ref = csharp_type(swift_type, kinds)
                modifier = "required " if is_ref and not cs_type.endswith("?") else ""
                chunks.append(f'    [JsonPropertyName("{field}")]')
                chunks.append(
                    f"    public {modifier}{cs_type} {pascal(field)} {{ get; init; }}"
                )
            chunks.append("}")
        chunks.append("")
    return "\n".join(chunks).rstrip() + "\n"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true", help="只校验，不写文件")
    args = parser.parse_args()

    files = sorted(SOURCE_DIR.glob("*.swift"))
    if not files:
        print(f"没有找到契约源文件：{SOURCE_DIR}", file=sys.stderr)
        return 1

    declarations: list[tuple[str, str, list]] = []
    seen: set[str] = set()
    try:
        for path in files:
            for item in parse_file(path):
                if item[1] in seen:
                    raise ContractError(f"契约类型重名：{item[1]}")
                seen.add(item[1])
                declarations.append(item)
        content = render(declarations)
    except ContractError as error:
        print(f"生成失败：{error}", file=sys.stderr)
        return 1

    if args.check:
        current = OUTPUT.read_text(encoding="utf-8") if OUTPUT.exists() else ""
        if current != content:
            print(f"契约与生成物不一致：{OUTPUT.relative_to(ROOT)}", file=sys.stderr)
            print("运行 python3 Tools/contract/gen_csharp.py 重新生成", file=sys.stderr)
            return 1
        print(f"C# 契约一致：{len(declarations)} 个类型")
        return 0

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(content, encoding="utf-8")
    print(f"已生成 {OUTPUT.relative_to(ROOT)}（{len(declarations)} 个类型）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())