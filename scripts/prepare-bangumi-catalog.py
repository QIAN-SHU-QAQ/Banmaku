"""Generate the bundled catalog from a verified bangumi/Archive release ZIP."""

import argparse
import gzip
import json
import re
from datetime import date
from pathlib import Path
from zipfile import ZipFile


def aliases(infobox):
    match = re.search(r"^\|别名\s*=\s*([^\r\n]*)", infobox, re.MULTILINE)
    if not match:
        return []
    value = match.group(1).strip()
    if value.startswith("{"):
        end = infobox.find("}", match.start(1))
        if end < 0:
            return []
        rows = re.findall(r"^\s*\[([^\r\n]+)\]\s*$",
                          infobox[match.start(1):end], re.MULTILINE)
        return [row.split("|", 1)[-1].strip() for row in rows]
    return [value] if value else []


def catalog_row(subject):
    original = subject["name"].strip()
    title = subject["name_cn"].strip() or original
    if not title:
        return None

    tags = subject["meta_tags"]
    community_tags = {tag["name"] for tag in subject["tags"][:12]}
    if "中国" in tags or "国产" in tags:
        region = "国产动漫"
    elif "日本" in tags:
        region = "日本动漫"
    elif "国产" in community_tags or "国产动画" in community_tags:
        region = "国产动漫"
    elif "日本" in community_tags or "日本动画" in community_tags:
        region = "日本动漫"
    else:
        region = None

    alternate_titles = list(dict.fromkeys([original, *aliases(subject["infobox"])]))
    favorite = subject["favorite"]
    popularity = 2 * favorite.get("done", 0) + favorite.get("doing", 0) + favorite.get("wish", 0)
    try:
        air_date = date.fromisoformat(subject.get("date") or "").isoformat()
    except ValueError:
        air_date = None
    return popularity, {
        "id": f"bangumi:{subject['id']}",
        "title": title,
        "aliases": [name for name in alternate_titles if name and name != title],
        "region": region,
        "year": (subject["date"] or "")[:4] or None,
        "airDate": air_date,
        "collectionCount": sum(favorite.values()),
        "ratingCount": sum(subject["score_details"].values()) if isinstance(subject.get("score_details"), dict) else None,
        "rating": subject["score"] or None,
        "genre": "、".join(tags[:4]) or None,
        "description": subject["summary"].strip() or None,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("snapshot", help="UTC date of the Bangumi archive, YYYY-MM-DD")
    parser.add_argument("--output", type=Path, default=Path("assets/catalog/bangumi.json.gz"))
    args = parser.parse_args()

    with ZipFile(args.archive) as archive, archive.open("subject.jsonlines") as subjects:
        rows = []
        for line in subjects:
            subject = json.loads(line)
            if subject["type"] == 2 and not subject["nsfw"]:
                row = catalog_row(subject)
                if row is not None:
                    rows.append(row)
    rows.sort(key=lambda row: (-row[0], row[1]["id"]))
    document = {
        "date": args.snapshot,
        "works": [{key: value for key, value in row.items() if value is not None and value != "" and value != []}
                  for _, row in rows],
    }
    payload = json.dumps(document, ensure_ascii=False, separators=(",", ":")).encode()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_bytes(gzip.compress(payload, mtime=0))
    print(f"{len(rows)} works, {args.output.stat().st_size} bytes")


if __name__ == "__main__":
    main()
