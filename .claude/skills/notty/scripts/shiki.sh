#!/usr/bin/env bash
# Real Shikimori data, for checking parsing on live titles.
#   shiki.sh search "Её заветное желание"
#   shiki.sh anime 32281            details (names, license_name_ru…)
#   shiki.sh franchise 32281        the franchise graph: nodes + links
# Needs shikimori.io in the environment's allowed hosts (the "notes-app"
# cloud environment has it). shikimori.one answers 403 now: use .io.
set -uo pipefail
B=https://shikimori.io/api
UA="Notty/1.0 (notes app; dev check)"
case "${1:-}" in
  search)
    q=$(python3 -c 'import urllib.parse,sys;print(urllib.parse.quote(sys.argv[1]))' "$2")
    curl -s -A "$UA" "$B/animes?search=$q&limit=30&censored=false" |
      python3 -c 'import sys,json
for x in json.load(sys.stdin): print(x["id"], x["kind"], (x.get("aired_on") or "")[:4], x.get("russian"), "|", x["name"])' ;;
  anime)
    curl -s -A "$UA" "$B/animes/$2" | python3 -c 'import sys,json
d=json.load(sys.stdin)
for k in ["id","kind","russian","name","license_name_ru","english","synonyms","episodes","status","aired_on","franchise"]: print(k+":", d.get(k))' ;;
  franchise)
    curl -s -A "$UA" "$B/animes/$2/franchise" | python3 -c 'import sys,json
d=json.load(sys.stdin)
names={n["id"]:n["name"] for n in d["nodes"]}
for n in sorted(d["nodes"], key=lambda n: n.get("date") or 0): print("N", n["id"], n["kind"], n.get("year"), n["name"])
for l in d["links"]: print("L", names.get(l["source_id"]), "-", l["relation"], "->", names.get(l["target_id"]))' ;;
  *) sed -n 2,7p "$0"; exit 1 ;;
esac
