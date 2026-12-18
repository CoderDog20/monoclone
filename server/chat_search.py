"""Search inside saved chats, so a phrase you said finds the chat even when its title does not say so."""
import re
import unicodedata

_PICTURE = re.compile(r"!\[[^\]]*\]\(mc-image:[^)]*\)")


def _fold(text):
    """Lower case and no accents, so 'Cafe' finds 'café'. Lengths can change, so only used for matching."""
    return unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode().lower()


def _around(text, needle):
    flat = " ".join(text.split())
    at = _fold(flat).find(needle)
    if at < 0 or len(_fold(flat)) != len(flat):  # accents changed the length: show the start instead
        return flat[:90]
    start, end = max(0, at - 30), min(len(flat), at + len(needle) + 60)
    return ("…" if start else "") + flat[start:end].strip() + ("…" if end < len(flat) else "")


def best_message(chat, terms, phrase):
    """The message that best matches: the whole phrase beats separate words, and your words beat the reply."""
    best = None
    for m in chat.get("messages") or []:
        text = _PICTURE.sub("[picture]", m.get("text") or "")
        folded = _fold(text)
        whole = phrase in folded
        if not (whole or all(t in folded for t in terms)): continue
        user = m.get("role") == "user"
        score = (2 if whole else 0) + (1 if user else 0)
        if best is None or score > best[0]:
            best = (score, "You" if user else "Reply", _around(text, phrase if whole else terms[0]))
        if score == 3: break
    return best


def search(chats, query, limit=40):
    """[{id, speaker, snippet}] for chats with a message holding every word of the query, newest chat first."""
    terms = [_fold(t) for t in query.split() if t.strip()]
    if not terms: return []
    phrase = " ".join(terms)
    found = []
    for chat in chats:
        if not chat or chat.get("deleted") or not chat.get("messages"): continue
        hit = best_message(chat, terms, phrase)
        if hit: found.append((chat.get("updated", 0), {"id": chat["id"], "speaker": hit[1], "snippet": hit[2]}))
    found.sort(key=lambda pair: -pair[0])
    return [item for _, item in found[:limit]]
