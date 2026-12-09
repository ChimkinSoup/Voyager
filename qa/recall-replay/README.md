# Memory recall replay

Measures which memories each recall method (GAIA_MEMORY_TOPICS_HLD.md §4) gives a set of
messages, against two real memory stores, with real Haiku calls.

- `cases.json`: 36 messages, each with `must` (groups of memory ids; a group passes when any
  of its ids is picked) and `ok` (relevant, not counted as extra). `store` is `juno` (Juno's
  profile, real misses taken from Gaia chats plus written ones) or `qa` (the gaiaqa profile's
  327 memories). `kind`: real-miss, implied, named-control, negative.
- `export_stores.py`: copies both profiles' active memories and topics, read-only, to `out/`.
  `out/` is git-ignored: it holds Juno's memories.
- `stage1_test.dart`: runs the real stage 1 (`gaiaRecallCandidates`) on every case.
- `replay.py`: runs the methods and prints which cases pass. Each Haiku call goes through
  `claude -p` like Gaia's utility runner, on `--config-dir` (`~/.claude-1` by default), and
  counts against that plan. A full run of four methods twice is about 500 calls, about 4 minutes.

```
python -I qa/recall-replay/export_stores.py
flutter test qa/recall-replay/stage1_test.dart
python -I qa/recall-replay/replay.py --methods A,Bp,Cf,Cp --runs 2
```

Methods: `A` today (stage 1's top 40, today's prompt); `B` every memory, today's prompt;
`Bp` every memory, a prompt asking for implied memories; `C` tree walk, Haiku opens topics if
it wants; `Cf` tree walk, Haiku must open 2 to 4 topics; `Cp` tree walk with stage 1's two best
topics opened before the first call. Labels were written by Claude on 2026-12-08, and Bp's
prompt was written after seeing the misses, so treat its scores as optimistic. Two runs of the
same method differ by up to about 5 of 66.

Results of 2026-12-08 (two runs each, every needed memory picked, of 66):

| A | B | Bp | C | Cf | Cp |
|---|---|---|---|---|---|
| 36 | 50 | 61, then 56 | 57, then 55 | 61 | 58 |
