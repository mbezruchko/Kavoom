#!/usr/bin/env python3
"""Keeps a filter that names no site from stopping a whole page, as it doesn't in the blockers its list is written for.

In EasyList and the other lists, written for Adblock Plus and uBlock Origin, a filter with no type, such as Liste FR's
`.com/sponsors/`, is for what a page loads and the frames in it, never for the page itself: only a filter for a whole
site (`||ads.example^`) or one that says `$document` or `$popup` stops a page. In WebKit a rule with no `resource-type`
takes in documents of every kind, the page's own included, so converted as it is, `.com/sponsors/` stopped
github.com/sponsors/<name> with "A blocker stopped this page".

So each rule that could stop a page without being meant to (it blocks, its URL filter is more than a site, it isn't for
other sites' loads only, nor for frames only, and it takes in documents) becomes, where it stands, the same rule for
everything a page loads but documents, with the same rule for documents in frames right after it, so the exceptions
further down undo both. Every load is stopped as it was, except a page itself, and except a popup, which only a `$popup`
filter stops.

The two stay in one list: WebKit reads each address a page loads through every list from its start, and frames' rules in
a list of their own made that half as long again.

  split_page_rules.py <converted.json> <out.json>
"""
import json
import re
import sys

# A filter for a whole site, as SafariConverterLib writes `||host^`: ^[^:]+://+([^:/]+\.)?host\.example[/:]
SITE = re.compile(r"^\^\[\^:\]\+://\+\(\[\^:/\]\+\\\.\)\?[^\[\]()*+?|{}^$]+\[/:\]$")
# Every resource type but documents, for Safari 18.4.
NOT_DOCUMENTS = ["image", "style-sheet", "script", "font", "media", "svg-document", "ping", "fetch", "websocket",
                 "other"]


def stops_pages(rule):
    """Whether a rule can stop a page that the filter it comes from leaves alone."""
    trigger = rule["trigger"]
    if rule["action"]["type"] != "block" or SITE.match(trigger["url-filter"]):
        return False
    # A page you go to is first-party.
    if trigger.get("load-type") == ["third-party"]:
        return False
    context = trigger.get("load-context")
    if context is not None and "top-frame" not in context:
        return False
    types = trigger.get("resource-type")
    # Documents alone: from `$document` or `$popup`, for pages.
    return types is None or ("document" in types and types != ["document"])


def reaches_frames(trigger):
    """Whether a rule can match a document loading in a frame."""
    types, context = trigger.get("resource-type"), trigger.get("load-context")
    return (types is None or "document" in types) and (context is None or "child-frame" in context)


def split(rules):
    out = []
    for rule in rules:
        trigger = rule["trigger"]
        if stops_pages(rule):
            types = [t for t in trigger.get("resource-type", NOT_DOCUMENTS) if t != "document"]
            out.append({**rule, "trigger": {**trigger, "resource-type": types}})
            if reaches_frames(trigger):
                out.append({**rule, "trigger": {**trigger, "resource-type": ["document"],
                                                "load-context": ["child-frame"]}})
        else:
            out.append(rule)
    return out


def main():
    source, path = sys.argv[1:]
    with open(source) as f:
        rules = split(json.load(f))
    with open(path, "w") as f:
        json.dump(rules, f, separators=(",", ":"))


if __name__ == "__main__":
    main()
