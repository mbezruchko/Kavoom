#!/usr/bin/env python3
"""Takes the regional lists' filters with a wildcard into a rule list of their own, for the sites those lists are for.

WebKit reads each address a page loads through every rule. Filters for whole sites cost next to nothing, however many;
ones with a wildcard (`/banner/*.gif`) are what takes the time, and nine in ten come from the regional lists: EasyList
China, RU AdList, Liste FR and the others, written for sites in their languages. With them in, an address took four
times as long, on every page there is.

So a regional list's blocking filter with a wildcard goes to the regional rules, which Kavoom adds on the sites the
lists are for (ContentBlocker.isRegional): those in the regions' own domains, and those the lists name. It stays with
the rest if it names a site EasyList names too (youtube.com): those aren't one region's. The regional lists' other filters
stay as well. Exceptions go to both, in place: an exception reaches only the rules above it in its own list, so on a
regional site everything is blocked and let through as if the two were one.

  split_regional.py <ads.json> <easylist.json> <easylist.txt> <out ads.json> <out regional.json> <out sites.txt> <regional.txt>...

easylist.json is EasyList converted alone, as ads.json was.
"""
import json
import re
import sys

# The regions' own domains, the same as ContentBlocker.regionalDomains (a test says so).
DOMAINS = set("""ru su by kz ua xn--p1ai cn hk tw mo de at ch li fr be lu it sm va es ar mx cl co pe ve uy py bo ec nl cz
sk il in ma dz tn eg sa ae iq sy jo lb kw qa bh om ye ly sd ps lk bd np pk""".split())
# Not numeric addresses.
HOST = re.compile(r"^[a-z0-9-]+(\.[a-z0-9-]+)*\.(?!\d+$)[a-z0-9-]+$")
ANCHOR = "^[^:]+://+([^:/]+\\.)?"


def named(path):
    """The sites a list names: the ones a filter is for, and the ones whose addresses beyond the site it's about."""
    sites = set()
    with open(path, encoding="utf-8", errors="replace") as lines:
        for line in lines:
            line = line.strip()
            if not line or line[0] in "![":
                continue
            hiding = re.match(r"^([^#/|*\s]*?)#[@?$%]*#", line)
            if hiding:
                sites |= {d.strip().lower() for d in hiding[1].split(",") if d and d[0] != "~"}
                continue
            only = re.search(r"[$,]domain=([^,\s]+)", line)
            if only:
                sites |= {d.lower() for d in only[1].split("|") if d and d[0] != "~"}
            address = re.match(r"^(?:@@)?\|\|([a-z0-9.-]+)/[^$]", line.lower())
            if address:
                sites.add(address[1])
    return {site.removeprefix("www.") for site in sites if HOST.match(site)}


def covers(sites, host):
    """Whether a site, or one it's a part of, is among `sites`."""
    parts = host.split(".")
    return any(".".join(parts[i:]) in sites for i in range(len(parts) - 1))


def sites_of(rule):
    """The sites a converted rule names."""
    trigger = rule["trigger"]
    sites = {site.lstrip("*") for site in trigger.get("if-domain", [])}
    address = trigger["url-filter"]
    if address.startswith(ANCHOR):
        host = re.match(r"(?:[a-z0-9-]|\\\.)+", address[len(ANCHOR):])
        if host:
            sites.add(host[0].replace("\\.", ".").strip("."))
    return sites


def split(rules, easylist, easylist_sites):
    """The rules every page gets, and the regional ones."""
    key = lambda rule: json.dumps(rule, sort_keys=True)
    everywhere = {key(rule) for rule in easylist}
    general, regional = [], []
    for rule in rules:
        kind, address = rule["action"]["type"], rule["trigger"]["url-filter"]
        if kind == "ignore-previous-rules":
            general.append(rule)
            regional.append(rule)
        elif (kind == "block" and ".*" in address and address != ".*" and key(rule) not in everywhere
              and not any(covers(easylist_sites, site) for site in sites_of(rule))):
            regional.append(rule)
        else:
            general.append(rule)
    # Exceptions with nothing above them to undo.
    first = next((i for i, rule in enumerate(regional) if rule["action"]["type"] == "block"), len(regional))
    return general, regional[first:]


def main():
    rules, easylist = (json.load(open(path)) for path in sys.argv[1:3])
    easylist_sites = named(sys.argv[3])
    general, regional = split(rules, easylist, easylist_sites)
    sites = set().union(*map(named, sys.argv[7:]))
    sites = {s for s in sites if s.rsplit(".", 1)[1] not in DOMAINS and not covers(easylist_sites, s)}
    for path, part in ((sys.argv[4], general), (sys.argv[5], regional)):
        with open(path, "w") as out:
            json.dump(part, out, separators=(",", ":"))
    with open(sys.argv[6], "w") as out:
        out.write("\n".join(sorted(sites)) + "\n")
    print(f"{len(regional)} rules for {len(sites)} regional sites and the regions' own domains, {len(general)} for all")


if __name__ == "__main__":
    main()
