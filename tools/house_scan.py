#!/usr/bin/env python3
"""House-data lint: find house data and secret-shaped strings in tracked files (plan step 11).

The aim is a repository that can go public with no house data and no secrets. The scan reads every tracked text file
(`git ls-files`) and flags:

- ``entity``: a Home Assistant ``domain.object_id`` literal that is not a ``demo_`` id, a generic or test id, or on the allowlist;
- ``ipv4``: a private (RFC 1918 or CGNAT) address; ``ipv6``: a unique-local IPv6 address (the fc and fd ranges, so Tailscale's own prefix too); ``tailnet``: a ``*.ts.net`` host; ``localhost``: a ``*.local`` host other
  than ``example.local``;
- ``vin``: a 17-character VIN-shaped string; ``hex``: a 32- or 40-digit hex string that is not a git object of this
  repository, an action pin (``@<sha>``) or an allowlisted non-secret;
- ``reponame``: the private request repository's name (assembled in code so this file does not carry it);
- ``denylist``: a term from the owner's local denylist (``~/.config/fenton-hass/house_denylist.txt``, one term per line, ``#``
  comments; or the file ``HOUSE_SCAN_DENYLIST`` names; failing that ``~/hass-agents/house_denylist.txt``, which agents can write). The list is house data, never committed; with no file the rule is skipped.

``contracts/house_scan.json`` holds the allowlist and the **debt**: path prefixes whose existing hits are tolerated, each with a
reason and the tracked ledger check that clears it. A hit outside every debt prefix fails the check.

Output is counts and ``path:line rule`` only; a matched value is never printed.

    python3 tools/house_scan.py            # check: exit 1 on a hit outside the debt
    python3 tools/house_scan.py report     # counts per rule and per debt entry (also lists hits outside the debt)
    python3 tools/house_scan.py baseline   # hit counts by top-level path prefix, to write debt entries from
    python3 tools/house_scan.py denylist [--root DIR] [--required-from CONFIG]   # local denylist only: exit 1 on a hit, 3 when missing and required [--base-ref REF | --base-root DIR]
    ... [--config FILE]    # judge --root by this allowlist (the trusted base's), not the tree's own [--mode text|denylist|all] [--min-terms N]

Standard library only. Documentation: .agents/workflow/ci.md (repo checks).
"""

from __future__ import annotations

import argparse
from bisect import bisect_right
from concurrent.futures import ProcessPoolExecutor
import ipaddress
import json
import multiprocessing
import os
import re
import subprocess
import sys
from collections import Counter
from pathlib import Path
from typing import Dict, Iterable, Iterator, List, NamedTuple, Optional, Sequence, Set, Tuple

ROOT = Path(__file__).resolve().parents[1]
CONFIG_PATH = ROOT / "contracts" / "house_scan.json"
#: Where the local denylist lives when ``HOUSE_SCAN_DENYLIST`` is unset.
DENYLIST_DEFAULT = Path.home() / ".config" / "fenton-hass" / "house_denylist.txt"
#: The second default, for agents: they cannot write under the first folder (hooks protect it). First existing file wins.
DENYLIST_AGENT_DEFAULT = Path.home() / "hass-agents" / "house_denylist.txt"
MAX_BYTES = 1_000_000
#: Property lists, vector images and privacy manifests are text; only the denylist rule reads them (a term hides there), the other rules keep
#: skipping them so the recorded baselines hold.
TEXT_LIKE_SUFFIXES = frozenset({".plist", ".svg", ".xcprivacy"})
#: ``mode="all"`` (the go-public gate) reads every file whatever its suffix, to this size.
ALL_MODE_MAX_BYTES = 50_000_000
BINARY_SUFFIXES = frozenset({".png", ".jpg", ".jpeg", ".gif", ".heic", ".pdf", ".ttf", ".otf", ".mp4", ".mov", ".zip", ".icns",
                             ".car", ".a", ".xcprivacy", ".plist", ".ipa", ".woff", ".woff2", ".webp", ".svg"})
#: Source files where an id is only a house literal inside a string (elsewhere it is property access).
CODE_SUFFIXES = frozenset({".swift", ".py", ".sh", ".js", ".ts"})
#: Line-comment marker per code suffix: an id in a comment counts too (a comment is prose, so the whole comment is scanned).
COMMENT_MARK = {".swift": r"(?<!:)//", ".js": r"(?<!:)//", ".ts": r"(?<!:)//", ".py": "#", ".sh": "#"}

#: Home Assistant entity domains. ``domain.object_id`` is a house literal only for these.
DOMAINS = frozenset("""alarm_control_panel automation binary_sensor button calendar camera climate conversation counter cover
device_tracker event fan group humidifier image input_boolean input_button input_datetime input_number input_select input_text
lawn_mower light lock media_player notify number person remote scene schedule script select sensor siren stt sun switch text
timer todo tts update vacuum valve water_heater weather zone""".split())

# MARK: - Rules

_PRIVATE_IP = re.compile(
    r"(?<![\w.])(?:10\.\d{1,3}\.\d{1,3}\.\d{1,3}|192\.168\.\d{1,3}\.\d{1,3}|172\.(?:1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3}"
    r"|100\.(?:6[4-9]|[7-9]\d|1[01]\d|12[0-7])\.\d{1,3}\.\d{1,3})(?![\w.]*\w)")
_PRIVATE_PREFIX = re.compile(r"(?:10|192\.168|172|100)\.")
_IPV6_ULA = re.compile(r"(?<![\w:])f[cd][0-9a-f]{2}(?::[0-9a-f]{0,4}){2,}", re.I)
_IPV6_PREFIX = re.compile(r"f[cd][0-9a-f]{2}:", re.I | re.ASCII)
_TAILNET = re.compile(r"(?<![\w.-])[\w-]+(?:\.[\w-]+)*\.ts\.net\b", re.I)
_LOCAL_HOST = re.compile(r"(?<![\w.-])((?:[A-Za-z0-9][A-Za-z0-9-]*\.)*[A-Za-z0-9][A-Za-z0-9-]*)\.local(?![\w(-]|\.\w)", re.I)
_INTERPOLATION = re.compile(r"\{[^{}\n]*\}")
_VIN = re.compile(r"(?<![0-9A-Za-z])[A-HJ-NPR-Z0-9]{17}(?![0-9A-Za-z])", re.I)
_VIN_DIGITS = re.compile(r"[0-9](?:[^0-9]*[0-9]){2}")
_HEX = re.compile(r"(?<![0-9A-Za-z@])(?:[0-9a-f]{40}|[0-9a-f]{32})(?![0-9A-Za-z])", re.I)
_HEX_RUN = re.compile(r"[0-9a-fA-F]{32}")
_ENTITY = re.compile(r"(?<![\w.])(" + "|".join(sorted(DOMAINS, key=len, reverse=True)) + r")\.([a-z0-9][a-z0-9_]*)\b"
                     r"(?!\.(?:md|json|swift|py|sh|yml|yaml|txt|png|html|plist)\b)")
_STRING = re.compile(r"\"(?:[^\"\\\n]|\\.)*\"|'(?:[^'\\\n]|\\.)*'|`[^`\n]*`")
def request_repo_pattern() -> "re.Pattern[str] | None":
    """A pattern for the private request repository's name, read from local configuration (``tools/request_repo.py``) at
    run time, so this source carries no name. ``None`` when none is configured."""
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    try:
        import request_repo
        name = (request_repo.resolve() or "").split("/")[-1]
    except Exception:  # noqa: BLE001  an unreadable setting means no pattern, never a failed scan
        name = ""
    finally:
        sys.path.pop(0)
    return re.compile(re.escape(name), re.I) if name else None


REPO_NAME = request_repo_pattern()
#: Printed (to stderr, no value) when the request-repository rule is off, so a quiet pass is never mistaken for coverage.
REPO_RULE_OFF = ("house_scan: request-repo rule off: no FENTON_REQUEST_REPO or local file; "
                 "the denylist must carry it")


def repo_rule_notice(pattern: "re.Pattern[str] | None") -> Optional[str]:
    """The one warning line when ``pattern`` (see :func:`request_repo_pattern`) is ``None``, else ``None``."""
    return REPO_RULE_OFF if pattern is None else None
#: Escapes that spell a character in source text: ``\\uXXXX`` (JSON, JavaScript, Python), ``\\u{X...}`` (Swift), ``\\xHH``
#: (Python, JavaScript) and the numeric HTML references ``&#46;`` and ``&#x2e;``. A copy of the line with them decoded is scanned
#: too, so an escaped dot cannot hide an id.
_ESCAPES = re.compile(r"\\u\{([0-9a-fA-F]{1,8})\}|\\u([0-9a-fA-F]{4})|\\x([0-9a-fA-F]{2})|&#[xX]([0-9a-fA-F]{1,6});|&#(\d{1,7});")
_ESCAPE_MARK = re.compile(r"\\[ux]|&#")
_LINE_BREAK = re.compile(r"\r\n|[\n\r\v\f\x1c-\x1e\x85\u2028\u2029]")
_OTHER_LINE_BREAK = re.compile(r"[\r\v\f\x1c-\x1e\x85\u2028\u2029]")
#: The one file whose own ``allow`` section may spell ids with escapes: they are allowlist entries, which the base scan
#: must not read as ids (see ``contracts/house_scan.json``).
CONFIG_REL = "contracts/house_scan.json"


#: Object ids that are really member or method names in prose and code (``zone.id``, ``counter.values()``).
GENERIC_MEMBERS = ("id", "name", "values", "keys", "items", "count", "first", "last", "value", "state", "title", "text", "strip",
                   "com", "org", "io", "net", "png", "jpg", "pdf", "json", "plist", "md", "swift", "py", "sh", "yml", "yaml", "txt", "html")


class Hit(NamedTuple):
    """One finding: where, and which rule. The matched text is deliberately not kept."""

    path: str
    line: int
    rule: str


class VocabularyTerm(NamedTuple):
    category: str
    term: str
    needle: str
    pattern: "re.Pattern[str]"
    words: Tuple[str, ...]


class VocabularyFilter(NamedTuple):
    prefilter: "re.Pattern[str]"
    candidates: "re.Pattern[str]"
    by_name: Dict[str, VocabularyTerm]
    by_needle: Dict[str, Tuple[str, ...]]
    prefixes: Dict[str, Tuple[str, ...]]
    order: Dict[str, int]


class Vocabulary(NamedTuple):
    version: int
    exclude: Tuple[str, ...]
    allowed_identifiers: Tuple[str, ...]
    buckets: Tuple[str, ...]
    classes: Dict[str, Tuple[Tuple[str, ...], Tuple[str, ...]]]
    baseline: Dict[str, Dict[str, Dict[str, int]]]
    terms: Tuple[VocabularyTerm, ...]
    allowed_pattern: "re.Pattern[str] | None"
    prefilter: "re.Pattern[str] | None"


class Config(NamedTuple):
    """The parsed ``contracts/house_scan.json``."""

    object_id_prefixes: Tuple[str, ...]
    object_id_words: Tuple[str, ...]
    object_ids: Set[str]
    hosts: Set[str]
    hex_values: Set[str]
    hex_paths: Tuple[str, ...]
    skip_prefixes: Tuple[str, ...]
    debt: List[dict]
    generic: Tuple[str, ...] = ()
    #: Whole service names (``light.turn_on``): the object id must equal one, never merely contain it.
    services: Tuple[str, ...] = ()
    #: Exact addresses (``allow.addresses``) that are not house data, such as the generic ones a private-range test needs. Never a range.
    addresses: Tuple[str, ...] = ()
    vocabulary: Optional[Vocabulary] = None


VOCABULARY_CLASSES = frozenset({"vendor", "house", "domain"})
ASCII_LOWER = str.maketrans("ABCDEFGHIJKLMNOPQRSTUVWXYZ", "abcdefghijklmnopqrstuvwxyz")
TERM_WORDS = re.compile(r"^[a-z0-9]+( [a-z0-9]+)*$")


def vocabulary_keys(value: object, keys: Set[str], label: str) -> dict:
    if not isinstance(value, dict) or set(value) != keys:
        raise ValueError(f"{label}: invalid keys")
    return value


def vocabulary_strings(value: object, label: str, empty: bool = False) -> Tuple[str, ...]:
    if not isinstance(value, list) or (not value and not empty) or any(not isinstance(x, str) for x in value):
        raise ValueError(f"{label}: expected strings")
    if len(value) != len(set(value)):
        raise ValueError(f"{label}: duplicate entries")
    return tuple(value)


def parse_vocabulary(value: object) -> Vocabulary:
    """Validate and compile the vocabulary; never print a matched value."""
    data = vocabulary_keys(value, {"version", "exclude", "allowedIdentifiers", "buckets", "classes", "baseline"}, "vocabulary")
    if type(data["version"]) is not int or data["version"] != 1:
        raise ValueError("vocabulary.version: expected 1")
    exclude = vocabulary_strings(data["exclude"], "vocabulary.exclude", empty=True)
    allowed = vocabulary_strings(data["allowedIdentifiers"], "vocabulary.allowedIdentifiers", empty=True)
    if any(not x for x in exclude + allowed):
        raise ValueError("vocabulary: empty exclusion or allowed identifier")
    buckets = vocabulary_strings(data["buckets"], "vocabulary.buckets")
    if "" not in buckets or any(x and not x.endswith("/") for x in buckets):
        raise ValueError("vocabulary.buckets: expected prefixes ending in / and a catch-all")
    if not isinstance(data["classes"], dict) or set(data["classes"]) - VOCABULARY_CLASSES:
        raise ValueError("vocabulary.classes: invalid classes")
    classes = {}
    terms = []
    seen = set()
    for category, item in data["classes"].items():
        entry = vocabulary_keys(item, {"paths", "terms"}, "vocabulary.classes")
        paths = vocabulary_strings(entry["paths"], "vocabulary.classes.paths")
        names = vocabulary_strings(entry["terms"], "vocabulary.classes.terms", empty=True)
        for term in names:
            if not TERM_WORDS.fullmatch(term) or term in seen:
                raise ValueError("vocabulary.classes.terms: invalid or duplicate term")
            seen.add(term)
            words = tuple(term.split(" "))
            needle = max(words, key=len)
            if needle == words[-1] and needle.endswith("y"):
                needle = needle[:-1]
            stem = "[ _-]?".join(re.escape(word) if index < len(words) - 1 or not word.endswith("y")
                                 else re.escape(word[:-1]) + "(?:y|ies)" for index, word in enumerate(words))
            terms.append(VocabularyTerm(category, term, needle, re.compile(stem), words))
        classes[category] = (paths, names)
    if not isinstance(data["baseline"], dict):
        raise ValueError("vocabulary.baseline: expected an object")
    baseline = {}
    for category, entries in data["baseline"].items():
        if category not in classes or not isinstance(entries, dict):
            raise ValueError("vocabulary.baseline: unknown class or invalid terms")
        baseline[category] = {}
        for term, counts in entries.items():
            if term not in classes[category][1] or not isinstance(counts, dict):
                raise ValueError("vocabulary.baseline: unknown term or invalid buckets")
            if any(bucket not in buckets or type(count) is not int or count < 1 for bucket, count in counts.items()):
                raise ValueError("vocabulary.baseline: unknown bucket or invalid count")
            baseline[category][term] = dict(counts)
    allowed_pattern = (re.compile("|".join(re.escape(x) for x in sorted(allowed, key=len, reverse=True)), re.I | re.ASCII)
                       if allowed else None)
    prefilter = vocabulary_prefilter(terms)
    return Vocabulary(data["version"], exclude, allowed, buckets, classes, baseline, tuple(terms), allowed_pattern, prefilter)


def vocabulary_prefilter(terms: Sequence[VocabularyTerm]) -> "re.Pattern[str] | None":
    """Group the union by first character so Python's regex compiler skips unrelated runs in C."""
    needles = sorted({term.needle for term in terms}, key=len, reverse=True)
    if not needles:
        return None
    groups = {}
    for needle in needles:
        groups.setdefault(needle[0], []).append(re.escape(needle))
    return re.compile("|".join("(?:" + "|".join(group) + ")" for group in groups.values()))


def vocabulary_filter(terms: Sequence[VocabularyTerm]) -> Optional[VocabularyFilter]:
    prefilter = vocabulary_prefilter(terms)
    if prefilter is None:
        return None
    by_name = {term.term: term for term in terms}
    by_needle = {}
    for term in terms:
        by_needle.setdefault(term.needle, []).append(term.term)
    needles = by_needle.keys()
    # The longest alternative wins at one offset; shorter prefixes and needles nested at later offsets are still candidates.
    prefixes = {needle: tuple(other for other in needles if needle.startswith(other)) for needle in needles}
    return VocabularyFilter(prefilter, re.compile("(?=(" + prefilter.pattern + "))"), by_name,
                            {needle: tuple(names) for needle, names in by_needle.items()}, prefixes,
                            {term.term: index for index, term in enumerate(terms)})


def vocabulary_lower(text: str) -> str:
    return text.lower() if text.isascii() else text.translate(ASCII_LOWER)


def has_escapes(text: str) -> bool:
    return "\\u" in text or "\\x" in text or "&#" in text


def ascii_alpha(char: str) -> bool:
    return "A" <= char <= "Z" or "a" <= char <= "z"


def ascii_upper(char: str) -> bool:
    return "A" <= char <= "Z"


def ascii_lower(char: str) -> bool:
    return "a" <= char <= "z"


def vocabulary_pass(text: str, term: VocabularyTerm, lowered: str) -> int:
    """Count accepted base stems, applying the boundary to the pre-masked original."""
    if term.needle not in lowered:
        return 0

    def char(index: int) -> str:
        return text[index] if 0 <= index < len(text) else ""

    def lower(index: int) -> str:
        return lowered[index] if 0 <= index < len(lowered) else ""

    def right(end: int) -> bool:
        return (end == len(text) or not ascii_alpha(char(end)) or
                (ascii_upper(char(end)) and (ascii_lower(char(end - 1)) or ascii_lower(char(end + 1)))))

    count = 0
    for match in term.pattern.finditer(lowered):
        a, b = match.span()
        left = (a == 0 or not ascii_alpha(char(a - 1)) or
                (ascii_upper(char(a)) and (ascii_lower(char(a - 1)) or ascii_lower(char(a + 1)))) or
                (len(term.words) >= 2 and len(term.words[0]) == 1 and ascii_upper(char(a)) and
                 ascii_upper(char(a + 1)) and ascii_lower(char(a + 2))))
        if not left:
            continue
        if right(b):
            count += 1
        elif not term.term.endswith(("y", "s")) and not (ascii_upper(char(b)) and ascii_lower(char(b - 1))):
            if lower(b) + lower(b + 1) == "es" and right(b + 2):
                count += 1
            elif lower(b) == "s" and right(b + 1):
                count += 1
    return count


def vocabulary_hits(path: str, line: int, text: str, vocabulary: Vocabulary,
                    terms: Optional[Tuple[VocabularyTerm, ...]] = None, raw_possible: bool = True,
                    decoded_possible: bool = True, allowed_possible: bool = True,
                    selection: Optional[VocabularyFilter] = None) -> List[Hit]:
    """Raw and independently prefiltered escape-decoded vocabulary hits; never retain matched text."""
    prefilter = selection.prefilter if selection is not None else vocabulary.prefilter
    if not text or prefilter is None:
        return []
    def prepare(value: str) -> Tuple[str, str]:
        lowered = vocabulary_lower(value)
        if not lowered or prefilter.search(lowered) is None:
            return value, ""
        if allowed_possible and vocabulary.allowed_pattern is not None and vocabulary.allowed_pattern.search(value):
            value = vocabulary.allowed_pattern.sub(lambda match: " " * len(match.group()), value)
            lowered = vocabulary_lower(value)
            if prefilter.search(lowered) is None:
                return value, ""
        return value, lowered
    raw_text, raw_lower = prepare(text) if raw_possible else (text, "")
    decoded = decode_escapes(text) if decoded_possible and has_escapes(text) else text
    decoded_text, decoded_lower = prepare(decoded) if decoded != text else (raw_text, raw_lower)
    raw_possible = bool(raw_lower)
    decoded_possible = decoded != text and bool(decoded_lower)
    if not raw_possible and not decoded_possible:
        return []
    if terms is None:
        terms = tuple(term for term in vocabulary.terms if any(path.startswith(prefix) for prefix in vocabulary.classes[term.category][0]))
    if selection is None:
        selection = vocabulary_filter(terms)
    if selection is None:
        return []
    candidates = set()
    for lowered in (raw_lower if raw_possible else "", decoded_lower if decoded_possible else ""):
        if lowered:
            for match in selection.candidates.finditer(lowered):
                for needle in selection.prefixes[match.group(1)]:
                    candidates.update(selection.by_needle[needle])
    hits = []
    for name in sorted(candidates, key=selection.order.__getitem__):
        term = selection.by_name[name]
        raw = vocabulary_pass(raw_text, term, raw_lower) if raw_possible else 0
        extra = vocabulary_pass(decoded_text, term, decoded_lower) if decoded_possible else 0
        hits.extend(Hit(path, line, f"vocab:{term.category}/{term.term.replace(' ', '-')}") for _ in range(max(raw, extra)))
    return hits


def vocabulary_excluded(path: str, vocabulary: Vocabulary) -> bool:
    return any(path == prefix if not prefix.endswith("/") else path.startswith(prefix) for prefix in vocabulary.exclude)


def vocabulary_bucket(path: str, vocabulary: Vocabulary) -> str:
    return max((prefix for prefix in vocabulary.buckets if path.startswith(prefix)), key=len)


def vocabulary_line_numbers(text: str, positions: Set[int]) -> Set[int]:
    """Map candidate offsets to splitlines() numbers without walking every line in Python."""
    if not positions:
        return set()
    if not _OTHER_LINE_BREAK.search(text):
        if len(positions) < 32:
            return {text.count("\n", 0, position) + 1 for position in positions}
        starts = [0, *(match.end() for match in re.finditer("\n", text))]
    else:
        starts = [0, *(match.end() for match in _LINE_BREAK.finditer(text))]
    return {bisect_right(starts, position) for position in positions}


def vocabulary_counts(hits: Sequence[Hit], vocabulary: Vocabulary) -> Dict[str, Dict[str, Dict[str, int]]]:
    """Return only positive, alphabetically sorted counts."""
    counts: Dict[str, Dict[str, Dict[str, int]]] = {}
    for hit in hits:
        _, key = hit.rule.split(":", 1)
        category, term = key.split("/", 1)
        term = term.replace("-", " ")
        buckets = counts.setdefault(category, {}).setdefault(term, {})
        bucket = vocabulary_bucket(hit.path, vocabulary)
        buckets[bucket] = buckets.get(bucket, 0) + 1
    return {category: {term: dict(sorted(buckets.items())) for term, buckets in sorted(terms.items())}
            for category, terms in sorted(counts.items())}


def scan_vocabulary(root: Path, cfg: Config) -> List[Hit]:
    """Scan tracked paths (including binary) and readable content independently of structural skips."""
    if cfg.vocabulary is None:
        return []
    paths = tracked_files(root)
    workers = scan_workers(len(paths))
    if workers > 1:
        chunks = [paths[index:index + 256] for index in range(0, len(paths), 256)]
        with scan_pool(workers) as pool:
            return [hit for group in pool.map(vocabulary_chunk, ((root, cfg, chunk) for chunk in chunks)) for hit in group]
    return vocabulary_chunk((root, cfg, paths))


def scan_workers(size: int) -> int:
    """Large trees amortize process startup; fixture repositories stay serial."""
    return min(4, os.cpu_count() or 1) if size > 500 else 1


def scan_pool(workers: int) -> ProcessPoolExecutor:
    methods = multiprocessing.get_all_start_methods()
    context = multiprocessing.get_context("fork" if "fork" in methods else "spawn")
    return ProcessPoolExecutor(max_workers=workers, mp_context=context)


def vocabulary_chunk(args: Tuple[Path, Config, List[str]]) -> List[Hit]:
    root, cfg, paths = args
    vocabulary = cfg.vocabulary
    if vocabulary is None:
        return []
    hits = []
    content_cfg = cfg._replace(skip_prefixes=())
    filters = {}
    for path in paths:
        if vocabulary_excluded(path, vocabulary) or not (root / path).exists() and not (root / path).is_symlink():
            continue
        active = {category for category, (paths, _) in vocabulary.classes.items() if any(path.startswith(prefix) for prefix in paths)}
        terms = tuple(term for term in vocabulary.terms if term.category in active)
        if not terms:
            continue
        key = tuple(sorted(active))
        if key not in filters:
            filters[key] = vocabulary_filter(terms)
        selection = filters[key]
        if selection is None:
            continue
        prefilter = selection.prefilter
        hits.extend(vocabulary_hits(path, 0, path, vocabulary, terms, selection=selection))
        text = readable(root, path, content_cfg, "denylist")
        if text is not None:
            raw_positions = {match.start() for match in prefilter.finditer(vocabulary_lower(text))}
            decoded = decode_escapes(text) if has_escapes(text) else text
            decoded_possible = decoded != text and prefilter.search(vocabulary_lower(decoded)) is not None
            escape_positions = {match.start() for match in _ESCAPE_MARK.finditer(text)} if decoded_possible else set()
            if not raw_positions and not escape_positions:
                continue
            allowed_possible = vocabulary.allowed_pattern is not None and (
                vocabulary.allowed_pattern.search(text) is not None or
                (decoded != text and vocabulary.allowed_pattern.search(decoded) is not None))
            numbers = vocabulary_line_numbers(text, raw_positions | escape_positions)
            raw_numbers = vocabulary_line_numbers(text, raw_positions) if escape_positions else numbers
            escape_numbers = vocabulary_line_numbers(text, escape_positions) if raw_positions else numbers
            lines = text.splitlines()
            for number in sorted(numbers):
                hits.extend(vocabulary_hits(path, number, lines[number - 1], vocabulary, terms, number in raw_numbers,
                                            number in escape_numbers, allowed_possible, selection))
    return hits


def vocabulary_problems(actual: dict, baseline: dict) -> List[str]:
    """Strict equality, including missing zeros."""
    problems = []
    keys = {(category, term, bucket) for data in (actual, baseline) for category, terms in data.items()
            for term, buckets in terms.items() for bucket in buckets}
    for category, term, bucket in sorted(keys):
        have = actual.get(category, {}).get(term, {}).get(bucket, 0)
        want = baseline.get(category, {}).get(term, {}).get(bucket, 0)
        if have > want:
            problems.append(f"vocab:{category}/{term.replace(' ', '-')}: {bucket or '(root)'} new occurrence: {have} hits, baseline {want}")
        elif have < want:
            problems.append(f"vocab:{category}/{term.replace(' ', '-')}: {bucket or '(root)'} baseline is stale; run "
                            f"python3 tools/house_scan.py vocabulary-baseline --write ({have} hits, baseline {want})")
    return problems


def vocabulary_monotonic(head: Vocabulary, base: Vocabulary) -> List[str]:
    """Compare policy and baseline, considering only buckets covered by base paths."""
    problems = []
    if head.version != base.version:
        problems.append("vocabulary version changed")
    if head.buckets != base.buckets:
        problems.append("vocabulary buckets changed")
    for category, (paths, terms) in base.classes.items():
        if category not in head.classes:
            problems.append(f"vocabulary class removed: {category}")
            continue
        head_paths, head_terms = head.classes[category]
        if any(term not in head_terms for term in terms):
            problems.append(f"vocabulary term removed: {category}")
        if any(not any(bp.startswith(hp) for hp in head_paths) for bp in paths):
            problems.append(f"vocabulary paths narrowed: {category}")
        for term, buckets in head.baseline.get(category, {}).items():
            if term not in terms:
                continue
            for bucket, count in buckets.items():
                if not any(bucket.startswith(prefix) for prefix in paths):
                    continue
                if count > base.baseline.get(category, {}).get(term, {}).get(bucket, 0):
                    problems.append(f"vocabulary baseline raised: {category}/{term.replace(' ', '-')} {bucket or '(root)'}")
    for label, old, new in (("exclude", base.exclude, head.exclude), ("allowedIdentifiers", base.allowed_identifiers, head.allowed_identifiers)):
        if set(new) - set(old):
            problems.append(f"vocabulary {label} added")
    return problems


def debt_monotonic(head: Config, base: Config) -> List[str]:
    problems = []
    previous = {entry.get("path"): entry for entry in base.debt}
    for entry in head.debt:
        path = entry.get("path")
        if path not in previous:
            problems.append(f"debt entry added: {path}")
            continue
        old = previous[path].get("baseline", {})
        new = entry.get("baseline", {})
        if isinstance(old, dict) and isinstance(new, dict):
            for rule, count in new.items():
                if type(count) is int and type(old.get(rule, 0)) is int and count > old.get(rule, 0):
                    problems.append(f"debt baseline raised: {path} {rule}")
    if set(head.skip_prefixes) - set(base.skip_prefixes):
        problems.append("allow.skip_prefixes added")
    return problems


def parse_addresses(entries: Sequence[object], denylist: Sequence[re.Pattern] = ()) -> Tuple[str, ...]:
    """The ``allow.addresses`` entries as normalized exact addresses.

    Raises:
        ValueError: an entry is not a single IPv4 or IPv6 address (a range, a prefix or a word), or matches a term of the private
            local ``denylist`` (the owner keeps their own network's prefix there, so it can never be allowed here)."""
    out: List[str] = []
    for entry in entries:
        try:
            address = str(ipaddress.ip_address(str(entry).strip()))
        except ValueError:
            raise ValueError(f"allow.addresses entry is not a single address: {entry!r}") from None
        if any(pattern.search(address) for pattern in denylist):
            raise ValueError("allow.addresses lists an address that matches the private denylist")
        out.append(address)
    return tuple(out)


def address_is_allowed(text: str, cfg: "Config") -> bool:
    """Is ``text`` (a match of the ipv4 or ipv6 rule) exactly one of the allowed addresses? A neighbour of one is not."""
    try:
        return str(ipaddress.ip_address(text)) in cfg.addresses
    except ValueError:
        return False


def load_config(path: Path = CONFIG_PATH) -> Config:
    """Read the allowlist and debt file; a missing file is an empty configuration; malformed data fails closed."""
    try:
        text = path.read_text(encoding="utf-8")
    except FileNotFoundError:
        text = "{}"
    except OSError as error:
        raise ValueError("house configuration unreadable") from error
    return config_from_json(text)


def config_from_json(text: str) -> Config:
    try:
        data = json.loads(text)
    except (ValueError, UnicodeError) as error:
        raise ValueError("house configuration is malformed JSON") from error
    if not isinstance(data, dict):
        raise ValueError("house configuration must be an object")
    allow = data.get("allow", {})
    if not isinstance(allow, dict):
        raise ValueError("house configuration allow must be an object")
    vocabulary = parse_vocabulary(data["vocabulary"]) if "vocabulary" in data else None
    return Config(
        tuple(allow.get("object_id_prefixes", ["demo_"])),
        tuple(allow.get("object_id_words", ["test", "example", "fixture", "sample", "placeholder"])),
        set(allow.get("object_ids", [])),
        {h.lower() for h in allow.get("hosts", ["example.local"])},
        {h.lower() for h in allow.get("hex", [])},
        tuple(allow.get("hex_paths", [])),
        tuple(allow.get("skip_prefixes", [])),
        list(data.get("debt", [])),
        tuple(allow.get("generic_members", GENERIC_MEMBERS)),
        tuple(allow.get("services", ["turn_on", "turn_off", "toggle", "add_item", "remove_item", "update_item", "install"])),
        parse_addresses(allow.get("addresses", []), load_denylist() if allow.get("addresses") else ()),
        vocabulary,
    )


def denylist_source(env: Optional[Dict[str, str]] = None) -> Tuple[Path, str]:
    """``(path, label)`` of the term list in use: ``env`` (``HOUSE_SCAN_DENYLIST``), ``config`` (the config folder's list) or
    ``agents`` (``~/hass-agents/house_denylist.txt``). The label is safe to print; the path never needs to be."""
    env = os.environ if env is None else env
    override = env.get("HOUSE_SCAN_DENYLIST")
    if override:
        return Path(override), "env"
    if DENYLIST_DEFAULT.is_file():
        return DENYLIST_DEFAULT, "config"
    if DENYLIST_AGENT_DEFAULT.is_file():
        return DENYLIST_AGENT_DEFAULT, "agents"
    return DENYLIST_DEFAULT, "config"


def load_denylist(env: Optional[Dict[str, str]] = None) -> List[re.Pattern]:
    """Compile the owner's local term list (case-insensitive, whole-word); empty when no file exists."""
    path, _label = denylist_source(env)
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
        mode = path.stat().st_mode & 0o777
    except OSError:
        return []
    if mode & 0o077:
        print(f"house_scan: warning: denylist {path} has mode {mode:03o}, expected 600", file=sys.stderr)
    terms = [t.strip() for t in lines if t.strip() and not t.strip().startswith("#")]
    return [re.compile(r"(?<![0-9A-Za-z])" + re.escape(t) + r"(?![0-9A-Za-z])", re.I) for t in terms]


def entity_is_allowed(domain: str, object_id: str, cfg: Config) -> bool:
    """Is ``domain.object_id`` a demo, generic or test id (or listed)? Allow words match whole ``_`` tokens, never substrings."""
    full = f"{domain}.{object_id}"
    if full in cfg.object_ids or object_id.startswith(cfg.object_id_prefixes) or object_id in cfg.generic or object_id in cfg.services:
        return True
    padded = f"_{object_id}_"
    return any(f"_{word}_" in padded for word in cfg.object_id_words)


def entity_zones(line: str, suffix: str) -> List[str]:
    """The parts of ``line`` where an entity-id match counts. Prose and data files: the whole line. Code: string literals (with
    ``{...}`` interpolations blanked, so ``f"{counter.values()}"`` is not an id) and the line comment, where prose names ids."""
    if suffix not in CODE_SUFFIXES:
        return [line]
    zones = [_INTERPOLATION.sub(lambda m: " " * len(m.group(0)), m.group(0)) for m in _STRING.finditer(line)]
    mark = re.search(COMMENT_MARK[suffix], line)
    if mark:
        zones.append(line[mark.start():])
    return zones


def decode_escapes(line: str) -> str:
    """``line`` with the escapes of :data:`_ESCAPES` replaced by their characters (an out-of-range code point is left as written)."""
    def one(m: "re.Match[str]") -> str:
        for group, base in ((1, 16), (2, 16), (3, 16), (4, 16), (5, 10)):
            digits = m.group(group)
            if digits is not None:
                code = int(digits, base)
                return chr(code) if code <= 0x10FFFF else m.group(0)
        return m.group(0)
    return _ESCAPES.sub(one, line)


def _line_hits(path: str, number: int, line: str, suffix: str, cfg: Config, denylist: Sequence[re.Pattern], known: Set[str],
               whole_line: bool = False, hex_possible: bool = True) -> List[Hit]:
    """Every finding on one line. ``whole_line`` reads the entire line as prose (the decoded copy: an escaped quote may have moved
    the string boundaries, so the zones of the raw line no longer say where an id counts)."""
    hits: List[Hit] = []
    if not denylist and "." not in line and ":" not in line and len(line) < 17:
        return hits  # nothing below can match a line this short without a dot, a colon or 17 characters
    if "." in line:
        comment = "#" if suffix in (".py", ".sh") else "//"
        if whole_line or suffix not in CODE_SUFFIXES or any(mark in line for mark in ('"', "'", "`", comment)):
            for zone in ([line] if whole_line else entity_zones(line, suffix)):
                for m in _ENTITY.finditer(zone):
                    if zone[m.end():m.end() + 1] == "(":
                        continue  # a method call such as ``counter.values()``
                    if not entity_is_allowed(m.group(1), m.group(2), cfg):
                        hits.append(Hit(path, number, "entity"))
        if _PRIVATE_PREFIX.search(line):
            hits.extend(Hit(path, number, "ipv4") for m in _PRIVATE_IP.finditer(line) if not address_is_allowed(m.group(0), cfg))
        lowered = line.lower()
        if ".ts.net" in lowered:
            hits.extend(Hit(path, number, "tailnet") for _ in _TAILNET.finditer(line))
        if ".local" in lowered:
            hits.extend(Hit(path, number, "localhost") for m in _LOCAL_HOST.finditer(line)
                        if f"{m.group(1)}.local".lower() not in cfg.hosts)
    if line.count(":") >= 2 and _IPV6_PREFIX.search(line):
        hits.extend(Hit(path, number, "ipv6") for m in _IPV6_ULA.finditer(line) if not address_is_allowed(m.group(0), cfg))
    for m in _VIN.finditer(line) if len(line) >= 17 and _VIN_DIGITS.search(line) else ():
        token = m.group(0)
        if token != token.upper() and token != token.lower():
            continue  # mixed case is base64 or a hash, not a VIN (a VIN is all upper, or all lower inside a lowercase id)
        if sum(c.isdigit() for c in token) >= 3 and sum(c.isalpha() for c in token) >= 3:
            hits.append(Hit(path, number, "vin"))
    for m in _HEX.finditer(line) if hex_possible and len(line) >= 32 and _HEX_RUN.search(line) else ():
        token = m.group(0).lower()
        if len(set(token)) <= 4 or path.startswith(cfg.hex_paths):
            continue  # a placeholder such as forty of one digit, or a path whose hex strings are known non-secrets
        if token not in cfg.hex_values and token not in known:
            hits.append(Hit(path, number, "hex"))
    if REPO_NAME is not None:
        hits.extend(Hit(path, number, "reponame") for _ in REPO_NAME.finditer(line))
    for pattern in denylist:
        hits.extend(Hit(path, number, "denylist") for _ in pattern.finditer(line))
    return hits


def scan_text(path: str, text: str, cfg: Config, denylist: Sequence[re.Pattern] = (), git_objects: Optional[Set[str]] = None,
              hex_possible: Optional[bool] = None) -> List[Hit]:
    """Every finding in one file's text. ``git_objects`` are hex strings known to be commits or objects of this repository.

    Each line is scanned as written and, when it holds an escape (see :func:`decode_escapes`), again decoded; the hits are the
    union, a rule counting the larger of the two scans on that line. The raw scan is kept because decoding can move string
    boundaries (an escaped quote), so it must never replace it. In ``contracts/house_scan.json`` the ``allow`` section is
    not decoded: its entries are written with escapes so the scan, judging the file by the base allowlist, does not read them as ids."""
    hits: List[Hit] = []
    suffix = Path(path).suffix
    known = git_objects or set()
    if hex_possible is None:
        hex_possible = _HEX_RUN.search(text) is not None or (has_escapes(text) and
                                                               _HEX_RUN.search(decode_escapes(text)) is not None)
    in_allow = False
    for number, line in enumerate(text.splitlines(), 1):
        if path == CONFIG_REL:
            if line.startswith('  "allow"'):
                in_allow = True
            elif in_allow and line.startswith("  }"):
                in_allow = False
        if not denylist and REPO_NAME is None and "." not in line and ":" not in line and not (hex_possible and len(line) >= 32):
            if (len(line) < 17 or _VIN_DIGITS.search(line) is None) and (in_allow or not has_escapes(line)):
                continue
        raw = _line_hits(path, number, line, suffix, cfg, denylist, known, hex_possible=hex_possible)
        decoded = decode_escapes(line) if not in_allow and has_escapes(line) else line
        if decoded == line:
            hits.extend(raw)
            continue
        counts_raw = Counter(h.rule for h in raw)
        extra = _line_hits(path, number, decoded, suffix, cfg, denylist, known, whole_line=True, hex_possible=hex_possible)
        counts_dec = Counter(h.rule for h in extra)
        hits.extend(raw)
        for rule, n in counts_dec.items():
            hits.extend(Hit(path, number, rule) for _ in range(max(0, n - counts_raw.get(rule, 0))))
    return hits


# MARK: - Repository walk

def tracked_files(root: Path = ROOT) -> List[str]:
    """Tracked paths from ``git ls-files`` (the working tree, so uncommitted edits are scanned too)."""
    if not (root / ".git").exists():  # a snapshot or an extracted archive: every file below it
        return sorted(str(p.relative_to(root)) for p in root.rglob("*") if p.is_file() and ".git" not in p.relative_to(root).parts)
    out = subprocess.run(["git", "-C", str(root), "ls-files", "-z"], capture_output=True, check=True).stdout
    return [p for p in out.decode("utf-8", "replace").split("\0") if p]


def git_known(root: Path, candidates: Set[str]) -> Set[str]:
    """Which candidate hex strings name an object in this repository (commits quoted in docs are not secrets)."""
    if not candidates or not (root / ".git").exists():
        return set()
    ordered = sorted(candidates)
    proc = subprocess.run(["git", "-C", str(root), "cat-file", "--batch-check"], input="\n".join(ordered) + "\n",
                          capture_output=True, text=True)
    return {c for c, row in zip(ordered, proc.stdout.splitlines()) if not row.endswith("missing")}


def readable(root: Path, rel: str, cfg: Config, mode: str = "text") -> Optional[str]:
    """The file's text, or None for binary, huge, skipped, missing or non-UTF-8 files.

    ``mode``: ``text`` (the default), ``denylist`` (also reads :data:`TEXT_LIKE_SUFFIXES`) or ``all`` (every suffix, ``skip_prefixes``
    ignored, to :data:`ALL_MODE_MAX_BYTES`, bytes that are not UTF-8 decoded lossily: nothing is skipped as binary)."""
    suffix = Path(rel).suffix.lower()
    path = root / rel
    if mode == "all":
        try:
            if not path.is_file() or path.is_symlink() or path.stat().st_size > ALL_MODE_MAX_BYTES:
                return None
            data = path.read_bytes()
        except OSError:
            return None
        text = data.decode("utf-8", "replace")
        if data[:2] in (b"\xff\xfe", b"\xfe\xff") or b"\x00" in data[:4096]:  # UTF-16 text: scan its decode too
            for codec in ("utf-16", "utf-16-le", "utf-16-be"):
                try:
                    text += "\n" + data.decode(codec)
                except UnicodeDecodeError:
                    continue
        return text
    if (suffix in BINARY_SUFFIXES and not (mode == "denylist" and suffix in TEXT_LIKE_SUFFIXES)) or rel.startswith(cfg.skip_prefixes):
        return None
    try:
        if not path.is_file() or path.stat().st_size > MAX_BYTES:
            return None
        return path.read_bytes().decode("utf-8")
    except (OSError, UnicodeDecodeError):
        return None


def oversize_files(root: Path, limit: Optional[int] = None) -> List[str]:
    """Tracked regular files larger than ``limit`` bytes: ``readable(mode="all")`` cannot scan them, so the go-public gate refuses them."""
    limit = ALL_MODE_MAX_BYTES if limit is None else limit
    found = []
    for rel in tracked_files(root):
        path = root / rel
        try:
            if path.is_file() and not path.is_symlink() and path.stat().st_size > limit:
                found.append(rel)
        except OSError:
            found.append(rel)
    return found


def scan_repo(root: Path = ROOT, cfg: Optional[Config] = None, denylist: Optional[Sequence[re.Pattern]] = None,
              mode: str = "text") -> List[Hit]:
    """Scan every tracked text file under ``root`` with ``cfg`` (default: the tree's own ``contracts/house_scan.json``; callers that
    judge somebody else's tree pass the trusted base's). ``mode`` is :func:`readable`'s."""
    cfg = cfg or load_config(root / "contracts" / "house_scan.json")
    denylist = load_denylist() if denylist is None else denylist
    texts = {}
    for rel in tracked_files(root):
        text = readable(root, rel, cfg, mode)
        if text is not None:
            texts[rel] = text
    raw_hex_files = {path for path, text in texts.items() if _HEX_RUN.search(text)}
    hex_files = raw_hex_files | {path for path, text in texts.items() if path not in raw_hex_files and
                                  has_escapes(text) and _HEX_RUN.search(decode_escapes(text))}
    candidates = {m.group(0).lower() for path in raw_hex_files for m in _HEX.finditer(texts[path])}
    known = git_known(root, candidates)
    workers = scan_workers(len(texts))
    if workers > 1:
        items = [(path, text, path in hex_files) for path, text in texts.items()]
        chunks = [items[index:index + 256] for index in range(0, len(items), 256)]
        with scan_pool(workers) as pool:
            return [hit for group in pool.map(structural_chunk, ((cfg, denylist, known, REPO_NAME, chunk) for chunk in chunks))
                    for hit in group]
    return structural_chunk((cfg, denylist, known, REPO_NAME, [(path, text, path in hex_files) for path, text in texts.items()]))


def structural_chunk(args: Tuple[Config, Sequence[re.Pattern], Set[str], "re.Pattern[str] | None", List[Tuple[str, str, bool]]]) -> List[Hit]:
    global REPO_NAME
    cfg, denylist, known, repo_pattern, items = args
    REPO_NAME = repo_pattern
    hits: List[Hit] = []
    for rel, text, hex_possible in items:
        hits.extend(scan_text(rel, text, cfg, denylist, known, hex_possible))
    return hits


def git_base(root: Path, ref: str) -> Tuple[str, str]:
    """Resolve merge-base, and read its committed config; errors are deliberately closed."""
    def git(*args: str) -> str:
        proc = subprocess.run(["git", "-C", str(root), *args], capture_output=True, text=True)
        if proc.returncode:
            raise ValueError("base ref or configuration unreadable")
        return proc.stdout
    merge = git("merge-base", ref, "HEAD").strip()
    if not merge:
        raise ValueError("base merge-base unreadable")
    return merge, git("show", f"{merge}:{CONFIG_REL}")


def changed_files(root: Path, merge: str) -> Set[str]:
    proc = subprocess.run(["git", "-C", str(root), "diff", "--name-only", merge, "--"], capture_output=True, text=True)
    if proc.returncode:
        raise ValueError("base changed files unreadable")
    return set(proc.stdout.splitlines())


def vocabulary_writer(path: Path, baseline: dict) -> None:
    """Replace only the baseline value so existing JSON escapes elsewhere stay byte-identical."""
    text = path.read_text(encoding="utf-8")
    section = re.search(r'^  "vocabulary"\s*:\s*\{', text, re.M)
    if section is None:
        raise ValueError("vocabulary section not found")
    key = re.search(r'^    "baseline"\s*:\s*', text[section.end():], re.M)
    if key is None:
        raise ValueError("vocabulary baseline not found")
    start = section.end() + key.end()
    _, length = json.JSONDecoder().raw_decode(text[start:])
    value = json.dumps(baseline, indent=2, ensure_ascii=False).replace("\n", "\n    ")
    path.write_text(text[:start] + value + text[start + length:], encoding="utf-8")


# MARK: - Debt

def debt_entry(path: str, debt: Sequence[dict]) -> Optional[dict]:
    """The debt entry whose ``path`` prefix covers ``path`` (longest prefix wins)."""
    best = None
    for entry in debt:
        prefix = str(entry.get("path", ""))
        if prefix and (path == prefix or path.startswith(prefix.rstrip("/") + "/") or (prefix.endswith("/") and path.startswith(prefix))):
            if best is None or len(prefix) > len(str(best["path"])):
                best = entry
    return best


def validate_debt(debt: Sequence[dict]) -> List[str]:
    """Every debt entry needs a path, a reason and a ledger check id; returns the problems."""
    problems = []
    for i, entry in enumerate(debt):
        for key in ("path", "reason", "check"):
            if not str(entry.get(key, "")).strip():
                problems.append(f"debt[{i}] has no {key}")
    return problems


def ratchet(covered: Dict[str, Counter], debt: Sequence[dict]) -> Tuple[List[str], List[str]]:
    """Compare each debt entry's hit counts with its ``baseline``, a ``{rule: count}`` ceiling. Returns (problems, notes): a rule's
    count above its baseline is a problem (new house data in a debt area, and a swap of one kind of hit for another fails
    too); a count below is a note to lower the baseline. An entry with no ``baseline`` mapping of integers is a problem, so
    the ceiling cannot be skipped."""
    problems: List[str] = []
    notes: List[str] = []
    for entry in debt:
        path = str(entry.get("path", ""))
        base = entry.get("baseline")
        if not isinstance(base, dict) or not all(isinstance(n, int) and not isinstance(n, bool) for n in base.values()):
            problems.append(f"debt {path} has no per-rule baseline mapping")
            continue
        counts = covered.get(path, Counter())
        for rule in sorted(set(base) | set(counts)):
            have, ceiling = counts.get(rule, 0), base.get(rule, 0)
            if have > ceiling:
                problems.append(f"debt {path} grew: {rule} {have} hits, baseline {ceiling} (new house data in a debt area)")
            elif have < ceiling:
                notes.append(f"debt {path} {rule} is down to {have} (baseline {ceiling}): lower the baseline in contracts/house_scan.json")
    return problems, notes


def split_hits(hits: Sequence[Hit], debt: Sequence[dict]) -> Tuple[Dict[str, Counter], List[Hit]]:
    """Hits grouped by the debt entry that covers them, and the hits that no entry covers."""
    covered: Dict[str, Counter] = {}
    new: List[Hit] = []
    for hit in hits:
        entry = debt_entry(hit.path, debt)
        if entry is None:
            new.append(hit)
        else:
            covered.setdefault(str(entry["path"]), Counter())[hit.rule] += 1
    return covered, new


def baseline(hits: Sequence[Hit], depth: int = 2) -> Dict[str, Counter]:
    """Hit counts per rule by path prefix of ``depth`` components (to write debt entries from)."""
    table: Dict[str, Counter] = {}
    for hit in hits:
        key = "/".join(hit.path.split("/")[:depth])
        table.setdefault(key, Counter())[hit.rule] += 1
    return table


# MARK: - Command line

def render(hits: Sequence[Hit], cfg: Config, denylist_active: bool, show_all: bool) -> Tuple[List[str], int]:
    """Report lines and the exit code (1 when a hit lies outside the debt, a rule outgrows its baseline or a debt entry is
    malformed). Local denylist hits are the owner's own list: counted and located apart, never against the CI baselines."""
    denied = [h for h in hits if h.rule == "denylist"]
    hits = [h for h in hits if h.rule != "denylist"]
    covered, new = split_hits(hits, cfg.debt)
    lines = [f"house_scan: {len(hits)} hit(s); {len(hits) - len(new)} in recorded debt, {len(new)} new "
             f"(local denylist {'on' if denylist_active else 'off'})"]
    if denylist_active:
        lines.append(f"  local denylist: {len(denied)} hit(s), not counted against the baselines")
        if show_all:
            lines.extend(f"    {h.path}:{h.line} denylist" for h in denied)
    for path, counter in sorted(covered.items()):
        entry = next(e for e in cfg.debt if e["path"] == path)
        detail = ", ".join(f"{r}={n}" for r, n in sorted(counter.items()))
        lines.append(f"  debt {path}: {sum(counter.values())} ({detail}) -> {entry['check']}")
    problems = validate_debt(cfg.debt)
    grew, notes = ratchet(covered, cfg.debt)
    problems = problems + grew
    lines.extend(f"  config: {p}" for p in problems)
    lines.extend(f"  note: {n}" for n in notes)
    if new:
        lines.append("  new hits outside the debt (path:line rule):")
        shown = new if show_all else new[:200]
        lines.extend(f"    {h.path}:{h.line} {h.rule}" for h in shown)
        if len(shown) < len(new):
            lines.append(f"    ... {len(new) - len(shown)} more")
    return lines, 1 if (new or problems) else 0


#: Exit code of the ``denylist`` command when the list is not loaded and the caller requires it.
EXIT_NOT_LOADED = 3


def denylist_required(config_path: Path) -> bool:
    """The ``denylist_required`` key of a triage config (default false; unreadable means false)."""
    try:
        return json.loads(config_path.read_text(encoding="utf-8")).get("denylist_required") is True
    except (OSError, ValueError, AttributeError):
        return False


def archive_to(root: Path, ref: str, target: Path) -> bool:
    """Extract ``ref`` of the git repository at ``root`` into ``target``; False when git cannot (an unknown ref)."""
    proc = subprocess.run(["git", "-C", str(root), "archive", "--format=tar", ref], capture_output=True)
    if proc.returncode:
        return False
    return subprocess.run(["tar", "-x", "-C", str(target)], input=proc.stdout).returncode == 0


def new_hits(hits: Sequence[Hit], base_hits: Sequence[Hit]) -> List[Hit]:
    """The hits a change adds: per path, the head's count beyond the base's (the last ones in the file, since lines shift)."""
    base_count = Counter(h.path for h in base_hits)
    by_path: Dict[str, List[Hit]] = {}
    for hit in hits:
        by_path.setdefault(hit.path, []).append(hit)
    added: List[Hit] = []
    for path, found in by_path.items():
        extra = len(found) - base_count.get(path, 0)
        if extra > 0:
            added.extend(sorted(found, key=lambda h: h.line)[-extra:])
    return sorted(added, key=lambda h: (h.path, h.line))


def denylist_command(root: Path, required: bool, base_root: Optional[Path] = None, base_ref: Optional[str] = None,
                     config: Optional[Path] = None, mode: str = "denylist", min_terms: int = 0) -> int:
    """Scan ``root`` for the local denylist only and print counts and ``path:line`` (never a term). Exit 0 clean, 1 on a hit,
    ``EXIT_NOT_LOADED`` when the list is missing and ``required``; a missing list that is optional only warns.

    Every denylist hit counts, whether or not its path is recorded debt in ``contracts/house_scan.json``. With ``base_root`` (or
    ``base_ref`` of the git repository at ``root``) only the hits the change adds against that base count, so debt that is still
    being scrubbed does not block every change; a base that cannot be read counts every hit as new.

    ``config`` is the allowlist file to judge ``root`` by: pass the trusted base's, never the tree under review (its own
    ``skip_prefixes`` could hide its hits); both trees are scanned with it. ``mode`` is :func:`readable`'s (``denylist`` reads
    plists and SVGs too; the go-public gate uses ``all``). ``min_terms`` refuses (``EXIT_NOT_LOADED``) a list shorter than that.
    """
    import tempfile
    denylist = load_denylist()
    if not denylist:
        print("house_scan: denylist not loaded" + (" (required)" if required else " (optional, continuing)"))
        return EXIT_NOT_LOADED if required else 0
    _path, source = denylist_source()
    print(f"house_scan: denylist source {source}, {len(denylist)} term(s)")
    if len(denylist) < min_terms:
        print(f"house_scan: denylist has {len(denylist)} term(s), fewer than the {min_terms} required")
        return EXIT_NOT_LOADED
    label = ""
    with tempfile.TemporaryDirectory() as tmp:
        if base_ref and base_root is None:
            base_root = Path(tmp) if archive_to(root, base_ref, Path(tmp)) else None
            if base_root is None:
                print(f"house_scan: base {base_ref} unreadable, counting every hit as new")
        # With a base the change is judged by the base's config (layer 1 never trusts the tree it scans); with none, by its own.
        path = config or ((base_root / "contracts" / "house_scan.json") if base_root is not None else root / "contracts" / "house_scan.json")
        cfg = load_config(path)
        hits = [h for h in scan_repo(root, cfg, denylist, mode) if h.rule == "denylist"]
        if base_root is not None:
            base_hits = [h for h in scan_repo(base_root, cfg, denylist, mode) if h.rule == "denylist"]
            hits = new_hits(hits, base_hits)
            label = " new"
    print(f"house_scan: denylist loaded, {len(hits)}{label} hit(s)")
    for hit in hits[:50]:
        print(f"  {hit.path}:{hit.line} denylist")
    big = oversize_files(root) if mode == "all" else []
    if big:  # a file the scan cannot read is not a clean file
        print(f"house_scan: {len(big)} file(s) over {ALL_MODE_MAX_BYTES // 1_000_000} MB cannot be scanned (refusing)")
        for rel in big[:20]:
            print(f"  {rel} oversize")
    return 1 if hits or big else 0


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(prog="house_scan.py", description=__doc__.split("\n\n")[0])
    parser.add_argument("command", nargs="?", default="check", choices=("check", "report", "baseline", "denylist", "vocabulary-baseline"))
    parser.add_argument("--root", default=str(ROOT))
    parser.add_argument("--required", choices=("true", "false"), help="denylist: refuse when the list is missing")
    parser.add_argument("--required-from", help="denylist: read the denylist_required key of this triage config")
    parser.add_argument("--base-root", help="denylist: count only the hits added against the tree in this directory")
    parser.add_argument("--base-ref", help="denylist: count only the hits added against this ref of the git repository at --root")
    parser.add_argument("--config", help="allowlist and debt file to judge --root by (default: the tree's own); pass the trusted base's "
                                         "when --root is a change under review")
    parser.add_argument("--mode", choices=("text", "denylist", "all"), default="denylist", help="denylist: which files are read (all: every suffix)")
    parser.add_argument("--min-terms", type=int, default=0, help="denylist: refuse a term list shorter than this")
    base = parser.add_mutually_exclusive_group()
    base.add_argument("--base", help="compare vocabulary and structural debt against this ref's merge-base")
    base.add_argument("--base-config", help="compare vocabulary and structural debt against this trusted configuration file")
    parser.add_argument("--write", action="store_true", help="vocabulary-baseline: replace only vocabulary.baseline")
    args = parser.parse_args(argv)
    notice = repo_rule_notice(REPO_NAME)
    if notice:
        print(notice, file=sys.stderr)
    root = Path(args.root)
    config = Path(args.config) if args.config else None
    if args.command == "denylist":
        required = args.required == "true" or (args.required is None and bool(args.required_from) and denylist_required(Path(args.required_from)))
        return denylist_command(root, required, Path(args.base_root) if args.base_root else None, args.base_ref, config, args.mode,
                                args.min_terms)
    if args.write and args.command != "vocabulary-baseline":
        print("house_scan: --write requires vocabulary-baseline", file=sys.stderr)
        return 2
    try:
        config = config or root / CONFIG_REL
        cfg = load_config(config)
        base_cfg = None
        merge = None
        if args.base:
            merge, text = git_base(root, args.base)
            base_cfg = config_from_json(text)
        elif args.base_config:
            path = Path(args.base_config)
            if not path.is_file() and (root / path).is_file():
                path = root / path
            base_cfg = config_from_json(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        print(f"house_scan: {error}", file=sys.stderr)
        return 2
    if args.command == "vocabulary-baseline":
        if cfg.vocabulary is None:
            print("house_scan: vocabulary configuration missing", file=sys.stderr)
            return 2
        actual = vocabulary_counts(scan_vocabulary(root, cfg), cfg.vocabulary)
        if base_cfg is not None and base_cfg.vocabulary is not None:
            if vocabulary_monotonic(cfg._replace(vocabulary=cfg.vocabulary._replace(baseline=actual)).vocabulary, base_cfg.vocabulary):
                print("house_scan: vocabulary baseline would raise or weaken the base", file=sys.stderr)
                return 1
        if args.write:
            try:
                vocabulary_writer(config, actual)
            except (OSError, ValueError) as error:
                print(f"house_scan: {error}", file=sys.stderr)
                return 2
        print(json.dumps(actual, indent=2, sort_keys=True))
        return 0
    denylist = load_denylist()
    hits = scan_repo(root, cfg, denylist)
    if args.command == "baseline":
        for key, counter in sorted(baseline(hits).items()):
            print(f"{key}: {sum(counter.values())} (" + ", ".join(f"{r}={n}" for r, n in sorted(counter.items())) + ")")
        return 0
    if args.command == "report":
        lines, _ = render(hits, cfg, bool(denylist), True)
        print("\n".join(lines))
        return 0
    problems = []
    if base_cfg is not None:
        problems.extend(debt_monotonic(cfg, base_cfg))
        if base_cfg.vocabulary is not None:
            if cfg.vocabulary is None:
                problems.append("vocabulary removed")
            else:
                problems.extend(vocabulary_monotonic(cfg.vocabulary, base_cfg.vocabulary))
        elif cfg.vocabulary is not None:
            print("house_scan: vocabulary introduced; equality only")
    vocab_hits = scan_vocabulary(root, cfg)
    if cfg.vocabulary is not None:
        actual = vocabulary_counts(vocab_hits, cfg.vocabulary)
        problems.extend(vocabulary_problems(actual, cfg.vocabulary.baseline))
    if merge is not None:
        try:
            changed = changed_files(root, merge)
        except ValueError as error:
            print(f"house_scan: {error}", file=sys.stderr)
            return 2
        hits.sort(key=lambda hit: (hit.path not in changed, hit.path, hit.line))
        vocab_hits.sort(key=lambda hit: (hit.path not in changed, hit.path, hit.line))
    lines, code = render(hits, cfg, bool(denylist), args.command == "report")
    print("\n".join(lines))
    if cfg.vocabulary is not None:
        print(f"house_scan: vocabulary {len(vocab_hits)} hit(s)")
    if problems:
        for problem in problems:
            print(f"  {problem}")
        for hit in vocab_hits[:50]:
            print(f"  {hit.path}:{hit.line} {hit.rule}")
    return 1 if code or problems else 0


if __name__ == "__main__":
    sys.exit(main())
