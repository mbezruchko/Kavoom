#!/usr/bin/env python3
"""Takes the hiding for named sites out of a WebKit rule list, for Kavoom to put on each site's pages itself.

WebKit works through a list's hiding rules for named sites (`if-domain`, from filters like EasyList's
`example.com##.ad`) on every document it loads, however few of them name the page's site: with EasyList's 24,000 that
held each page's first paint back by a third to half a second, on Wikipedia and The Guardian alike, where three of
them apply. Kavoom puts a site's own hiding on its pages as a style sheet instead (Kavoom/Web/SiteHiding.swift), from
the map this writes: every selector once (`selectors`), and for each site, as WebKit names it (`*example.com` for the
site and the sites under it), which of them hide something there (`sites`). A filter that removes what it picks
(`{remove:true;}`, `{display:none}`) hides it; one that gives it a style of its own (uBlock Origin's
`example.com##.bar:style(top: 0)`, converted as `.bar {top:0;}`) is left out, as the ad engine leaves out a list's CSS
(AdFilters.swift): a list writes no style into pages. WebKit couldn't read those either.

Not every rule can leave the list. In WebKit an exception later in a list undoes the rules before it, hiding included,
for the loads it matches: a site's hiding stays in the list wherever a later exception could match one of the site's
pages (an exception for that site, one above or below it, or one whose address names it), so that exception still
undoes it there.

Also left out of the list: the hiding for any site that only picks links by their address (`a[href*="ads.example"]`).
WebKit checks those against every link each time a page's style is worked out, three quarters of a second of work on
a page with as many links as a long Wikipedia article; what they hide is mostly stopped by the list's other rules.

The hiding that stays for some sites and not others is for documents alone. With no `resource-type` WebKit matched all
2,000 of those rules again for each image and script a page loads, a fifth of a millisecond each time, to hide what the
page's document had hidden already. (Only a frame a script writes, which loads no document, goes without them.)

  split_site_hiding.py <out-sites.json> <rules.json> <out-rules.json> [<rules.json> <out-rules.json> ...]

Each list in turn, their sites in one map.
"""
import json
import re
import sys

# A filter for a whole site, as SafariConverterLib writes `||host^`, with the host captured.
SITE_FILTER = re.compile(r"^\^\[\^:\]\+://\+\(\[\^:/\]\+\\\.\)\?((?:[a-z0-9-]+\\\.)+[a-z0-9-]+)", re.I)
# A selector that picks links by their address alone.
LINK_ONLY = re.compile(r"^a\[href[\^*$|~]?=")
# A style that only takes the element away.
REMOVES = re.compile(r"^\s*(remove\s*:\s*true|display\s*:\s*none(\s*!important)?)\s*;?\s*$", re.I)


def tidy(selector):
    """A selector to hide, or None for a filter that writes a style of its own."""
    found = re.match(r"^(.*?)\s*\{([^{}]*)\}\s*$", selector, re.S)
    if found:
        selector = found.group(1) if REMOVES.match(found.group(2)) else ""
    if not selector or any(c in selector for c in "{};@"):
        return None
    return selector


def selectors(text):
    """A selector list's selectors, split at its own commas (not those in brackets, parentheses or quotes)."""
    out, depth, quote, current = [], 0, None, ""
    for ch in text:
        if quote:
            if ch == quote:
                quote = None
        elif ch in "\"'":
            quote = ch
        elif ch in "([":
            depth += 1
        elif ch in ")]":
            depth -= 1
        elif ch == "," and depth == 0:
            out.append(current.strip())
            current = ""
            continue
        current += ch
    if current.strip():
        out.append(current.strip())
    return out


def bare(domain):
    return domain.lstrip("*").lower()


def overlap(a, b):
    """Whether two sites can share a page: the same, or one under the other."""
    return a == b or a.endswith("." + b) or b.endswith("." + a)


def reaches_pages(trigger):
    """Whether an exception can match a page's own document."""
    types, context = trigger.get("resource-type"), trigger.get("load-context")
    return (types is None or "document" in types) and (context is None or "top-frame" in context)


def excepted_sites(rule):
    """The sites an exception can match pages of: those it names, or the one its address filter is for."""
    trigger = rule["trigger"]
    sites = {bare(d) for d in trigger.get("if-domain", [])}
    found = SITE_FILTER.match(trigger.get("url-filter", ""))
    if found:
        sites.add(found.group(1).replace("\\.", ".").lower())
    return sites


def for_documents(rule):
    """A hiding rule that isn't for every page, matched as documents load and not again for all they load."""
    trigger = rule["trigger"]
    if "resource-type" in trigger or trigger == {"url-filter": ".*"}:
        return rule
    return {**rule, "trigger": {**trigger, "resource-type": ["document"]}}


def split(rules, sites):
    """The rules WebKit keeps; the hiding for each site that Kavoom puts on itself goes into `sites`."""
    # For each place in the list, the sites a later exception can match pages of: built from the end.
    later = [set() for _ in range(len(rules) + 1)]
    for i in range(len(rules) - 1, -1, -1):
        later[i] = later[i + 1]
        rule = rules[i]
        if rule["action"]["type"] == "ignore-previous-rules" and reaches_pages(rule["trigger"]):
            named = excepted_sites(rule)
            if named:
                later[i] = later[i + 1] | named
    kept = []
    for i, rule in enumerate(rules):
        trigger, action = rule["trigger"], rule["action"]
        if action["type"] != "css-display-none":
            kept.append(rule)
            continue
        named = set(trigger) - {"url-filter"}
        if not named and trigger["url-filter"] == ".*":
            # Hiding for every site: without the link-only selectors.
            chosen = [s for s in selectors(action["selector"]) if not LINK_ONLY.match(s)]
            if chosen:
                kept.append({**rule, "action": {**action, "selector": ", ".join(chosen)}})
            continue
        if named != {"if-domain"} or trigger["url-filter"] != ".*":
            kept.append(for_documents(rule))
            continue
        excepted = [d for d in trigger["if-domain"] if any(overlap(bare(d), e) for e in later[i + 1])]
        moving = [d for d in trigger["if-domain"] if d not in excepted]
        if excepted:
            kept.append(for_documents({**rule, "trigger": {**trigger, "if-domain": excepted}}))
        for domain in moving:
            listed = sites.setdefault(domain.lower(), [])
            for selector in selectors(action["selector"]):
                selector = tidy(selector)
                if selector and selector not in listed:
                    listed.append(selector)
    return kept


def main():
    sites_path, *pairs = sys.argv[1:]
    sites = {}
    for source, rules_path in zip(pairs[::2], pairs[1::2]):
        with open(source) as f:
            kept = split(json.load(f), sites)
        with open(rules_path, "w") as f:
            json.dump(kept, f, separators=(",", ":"))
    table, index = [], {}
    for listed in sites.values():
        for selector in listed:
            if selector not in index:
                index[selector] = len(table)
                table.append(selector)
    out = {"selectors": table, "sites": {site: [index[s] for s in sites[site]] for site in sorted(sites)}}
    with open(sites_path, "w") as f:
        json.dump(out, f, separators=(",", ":"), ensure_ascii=False)


if __name__ == "__main__":
    main()
