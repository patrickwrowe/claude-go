#!/usr/bin/env python3
"""Turn OpenCode Go's public model list into claude-go's model table.

Go's /v1/models states, per model, whether it trains on requests and how much
of the Go allowance it is given. Each text model becomes one row of the table:
id, enabled (yes or no) and a note, TAB separated. Embedding and decision
models are left out: Claude Code cannot drive them.

Usage: models-table.py < models.json > models.tsv

Exits 1, printing nothing on stdout, when the input is not a model list or
lists no text model, so that a bad answer from Go never replaces a good table.
"""
import json
import sys


def table_row(model):
    """The table row for one text model: (id, enabled, note)."""
    go_details = model.get("go") or {}
    allowance = (go_details.get("monthly_usage") or {}).get("go")
    if go_details.get("training"):
        return model["id"], "no", "TRAINS ON YOUR DATA; disabled by default"
    if allowance is None:
        return model["id"], "no", "free tier, which Go serves to OpenCode only; disabled"
    # "zdr" is Go's contractual zero-data-retention flag. Its privacy table gives the
    # retention period of the other models, and the API does not.
    retention = "zero data retention" if go_details.get("zdr") else "not ZDR, see Go's privacy table"
    return model["id"], "yes", f"Go allowance ${allowance}/month; {retention}"


def main():
    try:
        models = json.load(sys.stdin)["data"]
        rows = [table_row(model) for model in models if model.get("type") == "chat"]
    except (ValueError, KeyError, TypeError, AttributeError) as error:
        print(f"models-table.py: not a model list: {error!r}", file=sys.stderr)
        return 1
    if not rows:
        print("models-table.py: the list holds no text model", file=sys.stderr)
        return 1
    for row in rows:
        print("\t".join(row))
    return 0


if __name__ == "__main__":
    sys.exit(main())
