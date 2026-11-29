"""Regenerate the Convergence ledger and offline report from the frozen audit."""
import argparse
import csv
from hashlib import sha256
import json
from pathlib import Path
import re

SCOPES = ("功能", "UI", "动画", "交互")
COMPLETE = "完整实现且实际验证"
STATUSES = (COMPLETE, "已实现但未实际验证", "部分实现", "尚未实现", "存在缺陷", "外部条件阻塞")
EXCLUDED = "不适用于 Native"
DETAILS = {
    "web_behavior": "Web 实际行为",
    "native": "当前 Native 源码",
    "change": "修复内容",
    "tests": "自动化测试",
    "runtime": "实际运行证据",
    "visual": "截图或动画证据",
    "commit": "产品 Git 提交",
    "related": "关联审计 ID",
}
ALLOWED = set(DETAILS) | {"status"}
SOURCE = Path(__file__).resolve().parent


def load_rows(path):
    with path.open(encoding="utf-8-sig", newline="") as stream:
        return list(csv.DictReader(stream))


def save_rows(path, rows, empty_fields=None):
    with path.open("w", encoding="utf-8-sig", newline="") as stream:
        fields = list(dict.fromkeys(key for row in rows for key in row)) or empty_fields
        writer = csv.DictWriter(stream, fieldnames=fields)
        writer.writeheader()
        writer.writerows(rows)


def matrix_name(scope):
    return f"Uni-Native-{scope}对齐矩阵.csv"


def verify_baseline(path):
    expected = {
        name: digest
        for digest, name in (line.split("  ", 1) for line in (path / "SHA256SUMS").read_text().splitlines())
    }
    names = {matrix_name(scope) for scope in SCOPES} | {"Uni-Native-待完成项目优先级.csv"}
    if expected.keys() != names:
        raise SystemExit("基线清单缺少文件")
    for name, digest in expected.items():
        if sha256((path / name).read_bytes()).hexdigest() != digest:
            raise SystemExit(f"审计基线校验失败：{name}")


def update_row(original, change, priority):
    invalid = set(change) - ALLOWED
    if invalid:
        raise SystemExit(f"{original['ID']} 未知字段：{sorted(invalid)}")
    state = change.get("status", original["状态"])
    if state not in (*STATUSES, EXCLUDED) or (state == EXCLUDED) != (original["分母"] == "否"):
        raise SystemExit(f"{original['ID']} 状态与冻结分母冲突")
    if state == COMPLETE and original["状态"] != COMPLETE:
        required = ("web_behavior", "native", "change", "runtime", "commit")
        if any(not change.get(field) for field in required):
            raise SystemExit(f"{original['ID']} 完整验收缺少证据")
    if change.get("commit") and not re.fullmatch(r"[0-9a-f]{7,40}", change["commit"]):
        raise SystemExit(f"{original['ID']} 无效 Git 提交")
    current = dict(original)
    current["状态"] = state
    current["初始状态"] = original["状态"]
    current["优先级"] = priority
    for key, name in DETAILS.items():
        current[name] = change.get(key, "")
    return current


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("destination", type=Path)
    args = parser.parse_args()
    baseline = SOURCE / "baseline"
    verify_baseline(baseline)
    updates = json.loads((SOURCE / "acceptance.json").read_text())
    backlog = load_rows(baseline / "Uni-Native-待完成项目优先级.csv")
    priorities = {entry["ID"]: entry["优先级"] for entry in backlog}
    original = {scope: load_rows(baseline / matrix_name(scope)) for scope in SCOPES}
    ids = {row["ID"] for rows in original.values() for row in rows}
    if len(ids) != sum(map(len, original.values())):
        raise SystemExit("冻结审计的编号出现重复")
    supplemental = json.loads((SOURCE / "supplemental.json").read_text())
    extra_ids = {row["ID"] for row in supplemental}
    if ids & extra_ids or len(extra_ids) != len(supplemental):
        raise SystemExit("追加记录与既有编号冲突")
    if unknown := updates.keys() - ids:
        raise SystemExit(f"验收中出现未知编号：{sorted(unknown)}")
    for identifier, change in updates.items():
        related = set(change.get("related", "").split())
        if related - (ids | extra_ids) or identifier in related:
            raise SystemExit(f"{identifier} 关联编号无效")
    args.destination.mkdir(parents=True, exist_ok=True)
    current = {}
    for scope, rows in original.items():
        matrix = [update_row(row, updates.get(row["ID"], {}), priorities.get(row["ID"], "")) for row in rows]
        save_rows(args.destination / f"实时-{matrix_name(scope)}", matrix)
        current[scope] = matrix

    pending = [
        {"矩阵": scope, **row}
        for scope, matrix in current.items()
        for row in matrix
        if row["分母"] == "是" and row["状态"] != COMPLETE
    ]
    pending.sort(key=lambda row: (row["优先级"] or "P9", row["ID"]))
    save_rows(args.destination / "Uni-Native-实时剩余任务.csv", pending, ["矩阵", *current["功能"][0]])
    save_rows(args.destination / "Uni-Native-追加审计项.csv", supplemental, ["ID", "功能域", "目标单位", "状态"])
    payload = json.dumps({"scopes": current, "supplemental": supplemental,
                          "statuses": STATUSES, "complete": COMPLETE}, ensure_ascii=False)
    # Prevent values such as HTML source snippets from terminating the embedded JSON script.
    template = (SOURCE / "dashboard.html").read_text()
    if template.count("__EMBED_AUDIT_DATA__") != 1:
        raise SystemExit("仪表盘数据占位符必须恰好出现一次")
    rendered = template.replace("__EMBED_AUDIT_DATA__", payload.replace("<", "\\u003c"))
    (args.destination / "Uni-Native-Convergence-仪表盘.html").write_text(rendered)
    print(f"{len(ids)} 个原始条目 · {len(pending)} 条待完成或待验 · {len(supplemental)} 条追加")


if __name__ == "__main__":
    main()
