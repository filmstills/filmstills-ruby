# Changelog

## 0.1.1

API 1.9.0: who is in the shot.

- `frame(id, faces: true)` adds `people`: where each face is. `names: true` also adds the actor and the character. Names have a daily limit: past it `person` is empty, `named` is true and `people_note` says so.
- New argument `actor` in `search` and `film_frames`: only shots with this actor, by name or slug. Only on Pro ×10, otherwise the API answers 403 `actor_filter_not_in_plan`.

## 0.1.0

First version: every method of API 1.8.2.
