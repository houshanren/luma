#!/usr/bin/env python3
"""从 Swift 契约生成 Kotlin DTO。

真源：`Sources/LumaDomain/RemoteContract/*.swift` 中带 `// @wire` 标记的
`struct` 与 `String` 原始值 `enum`。Android 端不手写第二份 DTO。

用法：
    python3 Tools/contract/gen_kotlin.py            # 生成/覆盖
    python3 Tools/contract/gen_kotlin.py --check    # 只校验是否与生成物一致

约定（生成器只认这个子集，超出范围会直接报错而不是静默跳过）：
- 声明在文件顶层，缩进 0；
- 结构体只放存储属性，每个属性独占一行、缩进 4；
- 枚举只有 `case name`，原始值由 Swift 的 rawValue 隐式给出；
- 类型只允许 String / Int / Int64 / Double / Bool / 已声明的 wire 类型 /
  上述类型的数组与可选。
"""

from __future__ import annotations

import argparse
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
SOURCE_DIR = ROOT / "Sources" / "LumaDomain" / "RemoteContract"
OUTPUT = ROOT / "Generated" / "Contract" / "kotlin" / "LumaContract.kt"
KOTLIN_PACKAGE = "ai.luma.contract"

DECL_RE = re.compile(
    r"^(?:package|public)?\s*(struct|enum)\s+([A-Za-z_]\w*)\s*:\s*([^{]+)\{\s*$"
)
PROP_RE = re.compile(
    r"^\s{4}(?:package|public)?\s*(?:var|let)\s+([A-Za-z_]\w*)\s*:\s*(.+?)\s*$"
)
CASE_RE = re.compile(r"^\s{4}case\s+([A-Za-z_]\w*)\s*$")

SCALARS = {
    "String": "String",
    "Int": "Int",
    "Int64": "Long",
    "Double": "Double",
    "Float": "Float",
    "Bool": "Boolean",
}


class ContractError(Exception):
    pass


def kotlin_type(swift: str) -> str:
    text = swift.strip()
    nullable = text.endswith("?")
    if nullable:
        text = text[:-1].strip()
    array = re.fullmatch(r"\[(.+)\]", text)
    # `[String: Int]` 这类字典要先于数组判断：两者都以 [] 包起来。
    dictionary = re.fullmatch(r"\[([^\[\]]+):\s*([^\[\]]+)\]", text)
    if dictionary:
        base = f"Map<{kotlin_type(dictionary.group(1))}, {kotlin_type(dictionary.group(2))}>"
    elif array:
        base = f"List<{kotlin_type(array.group(1))}>"
    elif text in SCALARS:
        base = SCALARS[text]
    elif re.fullmatch(r"[A-Za-z_]\w*", text):
        base = text
    else:
        raise ContractError(f"不支持的属性类型：{swift}")
    return base + ("?" if nullable else "")


def upper_snake(name: str) -> str:
    return re.sub(r"(?<!^)(?=[A-Z])", "_", name).upper()


def parse_file(path: pathlib.Path) -> list[tuple[str, str, list]]:
    """返回 [(kind, name, members)]，member 为 (name, type) 或枚举 case。"""
    lines = path.read_text(encoding="utf-8").splitlines()
    declarations: list[tuple[str, str, list]] = []
    index = 0
    while index < len(lines):
        if lines[index].strip() != "// @wire":
            index += 1
            continue
        index += 1
        while index < len(lines) and not lines[index].strip():
            index += 1
        if index >= len(lines):
            raise ContractError(f"{path.name}: @wire 之后没有声明")
        match = DECL_RE.match(lines[index])
        if not match:
            raise ContractError(f"{path.name}:{index + 1}: 无法解析声明：{lines[index]}")
        kind, name, conformances = match.group(1), match.group(2), match.group(3)
        if kind == "enum" and not re.search(r"\bString\b", conformances):
            raise ContractError(f"{path.name}:{index + 1}: wire 枚举必须是 String 原始值")
        index += 1
        members: list = []
        while index < len(lines) and lines[index] != "}":
            line = lines[index]
            if kind == "struct":
                prop = PROP_RE.match(line)
                if prop:
                    # 计算属性（`var id: String { month }`）不进 wire，跳过。
                    if "{" in prop.group(2):
                        index += 1
                        continue
                    # 保留 Swift 原始类型，交给各语言生成器自行映射。
                    members.append((prop.group(1), prop.group(2)))
            else:
                case = CASE_RE.match(line)
                if case:
                    members.append(case.group(1))
            index += 1
        if index >= len(lines):
            raise ContractError(f"{path.name}: {name} 没有闭合")
        if not members:
            raise ContractError(f"{path.name}: {name} 没有任何字段")
        declarations.append((kind, name, members))
        index += 1
    return declarations


def render(declarations: list[tuple[str, str, list]]) -> str:
    chunks = [
        "// 由 Tools/contract/gen_kotlin.py 生成，请勿手改。",
        "// 源文件：Sources/LumaDomain/RemoteContract/*.swift",
        f"package {KOTLIN_PACKAGE}",
        "",
        "import kotlinx.serialization.SerialName",
        "import kotlinx.serialization.Serializable",
        "",
    ]
    for kind, name, members in declarations:
        if kind == "enum":
            chunks.append("@Serializable")
            chunks.append(f"enum class {name} {{")
            for case in members:
                chunks.append(f'    @SerialName("{case}") {upper_snake(case)},')
            chunks.append("}")
        else:
            chunks.append("@Serializable")
            chunks.append(f"data class {name}(")
            for index, (field, swift_type) in enumerate(members):
                comma = "," if index + 1 < len(members) else ""
                kotlin = kotlin_type(swift_type)
                # Swift 的可选字段在编码时会整键省略；kotlinx.serialization 只要没给默认值
                # 就要求键必须存在，于是「旧主机不返回新字段」会直接抛 MissingFieldException。
                # 可空一律补 `= null`，让字段缺席等价于 nil。
                default = " = null" if kotlin.endswith("?") else ""
                chunks.append(
                    f'    @SerialName("{field}") val {field}: {kotlin}{default}{comma}'
                )
            chunks.append(")")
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
    except ContractError as error:
        print(f"生成失败：{error}", file=sys.stderr)
        return 1

    content = render(declarations)

    if args.check:
        current = OUTPUT.read_text(encoding="utf-8") if OUTPUT.exists() else ""
        if current != content:
            print(f"契约与生成物不一致：{OUTPUT.relative_to(ROOT)}", file=sys.stderr)
            print("运行 python3 Tools/contract/gen_kotlin.py 重新生成", file=sys.stderr)
            return 1
        print(f"契约一致：{len(declarations)} 个类型")
        return 0

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_text(content, encoding="utf-8")
    print(f"已生成 {OUTPUT.relative_to(ROOT)}（{len(declarations)} 个类型）")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())