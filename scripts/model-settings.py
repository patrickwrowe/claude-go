#!/usr/bin/env python3
"""Add the model table to claude-go's Claude Code settings.

Reads the settings (JSON) on stdin and prints them with two keys added, so that
/model inside a session offers and accepts what claude-go accepts at launch:

- availableModels: the ids the table enables, then every MODEL argument (the
  session's own model and tiers, which the launcher has checked already; one
  may carry a suffix such as [1m]). Claude Code refuses a switch to any other
  model.
- modelPicker: one row per enabled model, labelled with its id and the table's
  note, in place of Claude Code's own lineup of Claude models.

Claude Code reads an availableModels entry as a prefix: "x" also allows "x-free".
So an enabled id is left out of both keys when a disabled id begins with it and
a hyphen. That model still works as a tier or with --model, and in such a
session its disabled sibling can be picked.

Usage: model-settings.py MODELS_TSV [MODEL...] < settings.json
"""
import csv
import json
import sys


def main():
    table_path, session_models = sys.argv[1], sys.argv[2:]
    enabled_by_id, notes = {}, {}
    with open(table_path, newline="") as table:
        for row in csv.reader(table, delimiter="\t", quoting=csv.QUOTE_NONE):
            # The launcher reads the first row of an id, so a later one does not count here either.
            if len(row) == 3 and row[0] not in enabled_by_id:
                enabled_by_id[row[0]], notes[row[0]] = row[1] == "yes", row[2]
    disabled = [model_id for model_id, is_enabled in enabled_by_id.items() if not is_enabled]
    offered = [
        model_id
        for model_id, is_enabled in enabled_by_id.items()
        if is_enabled and not any(other.startswith(model_id + "-") for other in disabled)
    ]
    settings = json.load(sys.stdin)
    settings["availableModels"] = list(dict.fromkeys(offered + session_models))
    settings["modelPicker"] = {
        "replaceBuiltInOptions": True,
        "options": [{"model": model_id, "label": model_id, "description": notes[model_id]} for model_id in offered],
    }
    json.dump(settings, sys.stdout, indent=2)


if __name__ == "__main__":
    main()
