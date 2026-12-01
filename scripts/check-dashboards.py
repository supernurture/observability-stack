"""Lint the provisioned dashboards: valid JSON, unique uids, and only the provisioned datasource uids."""
import json
import pathlib
import sys

KNOWN = {"prometheus", "loki", "tempo", "alertmanager"}
problems, uids = [], {}


def datasources(node):
    if isinstance(node, dict):
        ds = node.get("datasource")
        if isinstance(ds, dict) and "uid" in ds:
            yield ds["uid"]
        for value in node.values():
            yield from datasources(value)
    elif isinstance(node, list):
        for value in node:
            yield from datasources(value)


for path in sorted(pathlib.Path(sys.argv[1]).glob("*.json")):
    try:
        board = json.loads(path.read_text())
    except json.JSONDecodeError as err:
        problems.append(f"{path}: not JSON: {err}")
        continue
    uid = board.get("uid")
    if not uid:
        problems.append(f"{path}: no uid, so its links break on every reprovision")
    elif uid in uids:
        problems.append(f"{path}: uid {uid} already used by {uids[uid]}")
    uids[uid] = path
    ids = [p["id"] for p in board.get("panels", [])]
    if len(ids) != len(set(ids)):
        problems.append(f"{path}: duplicate panel ids")
    for ds in set(datasources(board)) - KNOWN:
        problems.append(f"{path}: datasource uid {ds!r} is not provisioned")

for problem in problems:
    print(problem)
print(f"{len(uids)} dashboards, {len(problems)} problems")
sys.exit(1 if problems else 0)
