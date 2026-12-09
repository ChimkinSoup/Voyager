"""Exports the active memories and topics of two profiles, read-only, for the replay.

python -I qa/recall-replay/export_stores.py
"""
import json
import os
import sqlite3
import sys

ROAMING = os.path.join(os.environ.get("APPDATA", r"C:\Users\Juno\AppData\Roaming"), "Voyager")
STORES = {"juno": "voyager", "qa": "voyager-profile-gaiaqa"}
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "out")


def export(profile, path):
    db = os.path.join(ROAMING, profile, "voyager.sqlite").replace("\\", "/")
    c = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
    topics = [dict(id=r[0], name=r[1], parentId=r[2]) for r in c.execute(
        "select id, name, parent_id from gaia_memory_topics_table where deleted_at is null")]
    memories = [dict(id=r[0], text=r[1], tags=json.loads(r[2] or "[]"), topicIds=json.loads(r[3] or "[]"),
                     pinned=bool(r[4])) for r in c.execute(
        "select id, body, tags_json, topic_ids_json, pinned from gaia_memories_table "
        "where deleted_at is null and status = 'active'")]
    with open(path, "w", encoding="utf-8") as f:
        json.dump(dict(topics=topics, memories=memories), f, ensure_ascii=False, indent=0)
    return len(topics), len(memories)


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    os.makedirs(OUT, exist_ok=True)
    for name, profile in STORES.items():
        print(name, *export(profile, os.path.join(OUT, f"store_{name}.json")))
