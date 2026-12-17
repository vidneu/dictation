"""Text post-processing for dictated utterances.

Mirrors Sources/DictationCore/PostProcessor.swift. Both read the same
text-rules.json and run the same fixtures (Tests/fixtures/postprocess-cases.json),
so keep the two implementations step-for-step identical.
"""
from __future__ import annotations

import json
from dataclasses import dataclass
from pathlib import Path

TRAILING_PUNCT = ".,;:!?"
SENTENCE_END = ".!?"
SOFT_END = ",;:"

DEFAULT_RULES_PATH = (
    Path(__file__).resolve().parents[1]
    / "Sources" / "DictationCore" / "Resources" / "text-rules.json"
)


def load_rules(path: Path | str | None = None) -> dict:
    with open(path or DEFAULT_RULES_PATH, encoding="utf-8") as f:
        return json.load(f)


def _split_trailing_punct(token: str) -> tuple[str, str]:
    end = len(token)
    while end > 0 and token[end - 1] in TRAILING_PUNCT:
        end -= 1
    return token[:end], token[end:]


def _capitalize_first(word: str) -> str:
    return word[:1].upper() + word[1:]


def _fix_end(prev: str, ch: str) -> str:
    """Give `prev` the sentence-ending punctuation `ch` of a removed filler."""
    if prev[-1:] in SOFT_END and prev[-1:] != "":
        return prev[:-1] + ch
    if prev[-1:] in SENTENCE_END and prev[-1:] != "":
        return prev
    return prev + ch


@dataclass
class _Item:
    is_command: bool
    text: str


class PostProcessor:
    """Stateful: remembers whether the previous output ended in a word
    (so the next one gets a leading space) or in a paragraph break
    (so the next one is capitalised)."""

    def __init__(self, rules: dict | None = None) -> None:
        rules = rules or load_rules()
        self.fillers = {w.lower() for w in rules["remove_fillers"]}
        self.capitalize_after_paragraph = rules["capitalize_after_paragraph"]
        self.join_space = rules["join_space"]
        commands = [(k.lower().split(), v) for k, v in rules["commands"].items()]
        # Longest command first so multi-word commands win.
        self.commands = sorted(commands, key=lambda c: -len(c[0]))
        self._needs_space = False
        self._carry_cap = False

    def reset(self) -> None:
        self._needs_space = False
        self._carry_cap = False

    def _match_command(self, cores: list[str], i: int):
        for words, value in self.commands:
            n = len(words)
            if i + n <= len(cores) and cores[i:i + n] == words:
                return n, value
        return None

    def process(self, text: str) -> str:
        tokens = text.split()
        parts = [_split_trailing_punct(t) for t in tokens]
        cores = [c.lower() for c, _ in parts]

        items: list[_Item] = []
        cap_next = self._carry_cap
        i = 0
        while i < len(tokens):
            match = self._match_command(cores, i)
            if match is not None:
                n, value = match
                items.append(_Item(True, value))
                if self.capitalize_after_paragraph and value.endswith("\n"):
                    cap_next = True
                i += n
                continue

            core, punct = parts[i]
            if cores[i] in self.fillers:
                if core[:1].isupper():
                    cap_next = True
                if punct and punct[-1] in SENTENCE_END and items and not items[-1].is_command:
                    items[-1].text = _fix_end(items[-1].text, punct[-1])
                i += 1
                continue

            word = tokens[i]
            if cap_next:
                word = _capitalize_first(word)
                cap_next = False
            items.append(_Item(False, word))
            i += 1

        if not items:
            return ""

        out = self.join_space if (self._needs_space and not items[0].is_command) else ""
        prev_is_word = False
        for item in items:
            if item.is_command:
                out += item.text
                prev_is_word = False
            else:
                if prev_is_word:
                    out += self.join_space
                out += item.text
                prev_is_word = True

        last = items[-1]
        self._needs_space = not last.is_command
        self._carry_cap = (
            last.is_command
            and self.capitalize_after_paragraph
            and last.text.endswith("\n")
        )
        return out
