# 003: K-Maxing runs in raids too, behind a toggle

Date: 2026-12-29. Decided by Kain.

## Context

Up to 1.2.1 the poll loop only looked at the meter in 5-player dungeons
(`IsInInstance()` type "party"), so nothing happened in raids. Kain pointed
at DBM, which plays sounds and shows images in raids on Forever. DBM does
nothing special for that: on Forever it marks itself restricted (secret
values, like us) and plays sounds with `PlaySoundFile(path, "Master")`.
Sound, music and our own frames are not restricted in raids, so the only
thing stopping K-Maxing was its own dungeon check.

## Decision

- K-Maxing runs in dungeons and raids. Raids are on by default; "Also run
  in raids" in the options, or `/kmax raids off`, keeps it to dungeons
  (saved as `BalenciagaMaxingDB.raids = false`).
- In a raid the group list is read from "raid1".."raid40" (which include
  us; `IsMe` drops our own row) instead of "party1".."party4".
- The steal banner works as in a dungeon. With up to 40 players a class is
  rarely unique, so the "only one of that class" path names the thief less
  often, and the meter's hidden name (drawn by the game) does most of the
  work. Same-class thieves are never guessed.
- Addon messages go to the RAID channel (already the case in `SendComm`).

`tests/raid_sim.lua` covers raids on and off, the raid list and the open world.
