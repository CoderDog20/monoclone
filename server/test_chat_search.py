"""Run: python3 server/test_chat_search.py"""
import chat_search as cs

chats = [
    {"id": "a", "updated": 5, "messages": [{"role": "user", "text": "make it fit my phone"}, {"role": "agent", "text": "Done, the pizza city is centered."}]},
    {"id": "b", "updated": 9, "messages": [{"role": "user", "text": "export my games from chess.com ![picture](mc-image:" + "a" * 32 + ".png)"}]},
    {"id": "c", "updated": 1, "deleted": True, "messages": [{"role": "user", "text": "fit my phone"}]},
    {"id": "d", "updated": 7, "messages": [{"role": "user", "text": "un café s'il vous plaît"}]},
    {"id": "e", "updated": 3, "messages": []},
]

hit = cs.search(chats, "FIT my phone")
assert [h["id"] for h in hit] == ["a"], hit  # deleted chat and empty chat are skipped
assert hit[0]["speaker"] == "You" and "fit my phone" in hit[0]["snippet"], hit
assert cs.search(chats, "pizza centered")[0]["speaker"] == "Reply"  # words need not touch; the reply is searched too
assert cs.search(chats, "cafe")[0]["id"] == "d"  # accents do not matter
assert "[picture]" in cs.search(chats, "chess.com")[0]["snippet"] and "mc-image" not in cs.search(chats, "chess.com")[0]["snippet"]
assert cs.search(chats, "zebra") == [] and cs.search(chats, "   ") == []
assert [h["id"] for h in cs.search(chats, "my")] == ["b", "a"]  # newest first
print("chat_search ok")
