"""Shared transcript checks and incremental session listing for both transports."""
import functools
import glob
import os


def would_lose_messages(current, incoming):
    """A newer edit clock is not proof that the editor saw every turn."""
    old = (current or {}).get("messages") or []
    new = incoming.get("messages") or []
    if len(new) < len(old):
        return True
    for before, after in zip(old, new):
        if before.get("role") != after.get("role"):
            return True
        text = before.get("text", "")
        replacement = after.get("text", "")
        if text == replacement:
            continue
        if before.get("role") == "user" or before.get("done", True) or not replacement.startswith(text):
            return True
    return False


@functools.lru_cache(maxsize=4096)
def _summary(path, identity, read, meta):
    # Only cache list fields. Atomic file replacement changes the identity.
    chat = read(path, None)
    if not chat:
        raise ValueError("Unreadable session file")
    if chat.get("messages") or chat.get("deleted"):
        return max(chat.get("updated", 0), chat.get("saved", 0)), meta(chat)
    return None


def listing(directory, since, read, meta, allowed=None):
    result = []
    for path in glob.iglob(os.path.join(directory, "*.json")):
        try:
            stat = os.stat(path)
        except FileNotFoundError:
            continue
        identity = stat.st_ino, stat.st_mtime_ns, stat.st_ctime_ns, stat.st_size
        entry = _summary(path, identity, read, meta)
        if entry and entry[0] > since and (allowed is None or allowed(entry[1])):
            result.append(entry[1])
    return result
