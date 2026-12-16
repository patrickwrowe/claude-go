#!/usr/bin/env python3
"""Compare config/models.tsv with Go's live model list.

Go's /v1/models states, per model, the API it speaks natively, whether it
trains on requests and how much of the Go allowance it is given. This turns
each live text model into the catalog row claude-go would write for it, and
reports where the catalog differs. Embedding and decision models are left
out: Claude Code cannot drive them.

Usage: sync-models.py CATALOG.tsv < models.json

Exits 1 only when the catalog holds something wrong: a model Go no longer
offers, a protocol Go has changed, or an enabled model Go now marks as training
on requests or free tier. A model Go has added is printed with its line, and on
its own exits 0: nothing breaks until someone wants it.
"""
import json
import sys

# Go's name for an API -> the catalog's protocol column.
PROTOCOLS = {"messages": "messages", "chat-completions": "chat", "responses": "responses"}


def row(model):
    """The catalog row for one live model: (protocol, enabled, note)."""
    go = model.get("go") or {}
    allowance = (go.get("monthly_usage") or {}).get("go")
    if "messages" in (model.get("api") or {}):
        protocol = "messages"
    else:
        # A model native to an API LiteLLM cannot speak (Gemini's) goes to Go's
        # Messages endpoint, which translates for every text model.
        protocol = PROTOCOLS.get(model.get("recommended_api"), "messages")
    if go.get("training"):
        return protocol, "no", "TRAINS ON YOUR DATA; disabled by default"
    if allowance is None:
        return protocol, "no", "free tier, which Go serves to OpenCode only; disabled"
    # "zdr" is Go's contractual zero-data-retention flag. Its privacy table gives the
    # retention period of the other models, and the API does not.
    retention = "zero data retention" if go.get("zdr") else "not ZDR, see Go's privacy table"
    return protocol, "yes", f"Go allowance ${allowance}/month; {retention}"


def main():
    live = {model["id"]: row(model) for model in json.load(sys.stdin)["data"] if model.get("type") == "chat"}
    catalog = {}
    with open(sys.argv[1], encoding="utf-8") as catalog_file:
        for line in catalog_file:
            cells = line.rstrip("\n").split("\t")
            if not line.lstrip().startswith("#") and len(cells) >= 3:
                catalog[cells[0]] = (cells[1], cells[2])

    protocol_order = list(PROTOCOLS.values())
    new = sorted(set(live) - set(catalog), key=lambda model_id: (protocol_order.index(live[model_id][0]), model_id))
    gone = sorted(set(catalog) - set(live))
    both = sorted(set(live) & set(catalog))
    moved = [model_id for model_id in both if live[model_id][0] != catalog[model_id][0]]
    unsafe = [model_id for model_id in both if catalog[model_id][1] == "yes" and live[model_id][1] == "no"]

    print(f"live Go text models: {len(live)}   catalog entries: {len(catalog)}")
    if new:
        print("\nNew on Go. Add these lines to config/models.tsv:")
        for model_id in new:
            print("\t".join((model_id, *live[model_id])))
    if gone:
        print("\nIn the catalog but not offered by Go any more. Delete these lines:")
        for model_id in gone:
            print(f"  - {model_id}")
    if moved:
        print("\nGo now serves these natively over another API. Change the protocol column:")
        for model_id in moved:
            print(f"  {model_id}: {catalog[model_id][0]} -> {live[model_id][0]}")
    if unsafe:
        print("\nEnabled in the catalog, but Go now says otherwise. Set enabled to no:")
        for model_id in unsafe:
            print(f"  {model_id}: {live[model_id][2]}")
    if not (new or gone or moved or unsafe):
        print("catalog is in sync.")
        return 0
    print("\nThen run: claude-go-ctl regen")
    return 1 if (gone or moved or unsafe) else 0


if __name__ == "__main__":
    sys.exit(main())
