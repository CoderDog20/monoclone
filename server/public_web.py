"""Read-only public web tools for MonoClone's local model runner."""
import http.client
import ipaddress
import json
import re
import socket
import ssl
import urllib.parse
import xml.etree.ElementTree as ET
from html.parser import HTMLParser

MAX_BYTES = 512 * 1024
MAX_TEXT = 12000
TLS = ssl.create_default_context()


def public_get(url):
    """Follow HTTP redirects, resolving and checking each destination before connecting."""
    for _ in range(5):
        if len(url) > 2048 or any(ch.isspace() or ord(ch) < 32 for ch in url):
            raise ValueError("Use a valid public HTTP or HTTPS URL.")
        parts = urllib.parse.urlsplit(url)
        ports = {"http": 80, "https": 443}
        port = ports.get(parts.scheme)
        if not port or not parts.hostname or parts.username is not None or parts.port not in (None, port):
            raise ValueError("Use a public HTTP or HTTPS URL without credentials or a custom port.")
        host = parts.hostname.encode("idna").decode("ascii")
        addresses = list(dict.fromkeys(
            address[4][0] for address in socket.getaddrinfo(host, port, type=socket.SOCK_STREAM)
        ))
        if not addresses or any(
            not ipaddress.ip_address(address).is_global or ipaddress.ip_address(address).is_multicast
            for address in addresses
        ):
            raise ValueError("The web tool can only open public Internet addresses.")

        def connect(_address, timeout, source_address=None):
            # Pin the connection to a checked address while retaining the original TLS hostname.
            last_error = None
            for address in addresses:
                try:
                    return socket.create_connection((address, port), timeout, source_address)
                except OSError as error:
                    last_error = error
            raise last_error

        if parts.scheme == "https":
            connection = http.client.HTTPSConnection(host, port, timeout=5, context=TLS)
        else:
            connection = http.client.HTTPConnection(host, port, timeout=5)
        connection._create_connection = connect
        path = urllib.parse.quote(parts.path or "/", safe="/%:@!$&'()*+,;=-._~")
        query = urllib.parse.quote(parts.query, safe="%=&/:?+@!$'()*;,~")
        try:
            connection.request("GET", path + ("?" + query if query else ""), headers={
                "User-Agent": "MonoClone/1.0 (read-only web client)",
                "Accept": "text/html, text/plain, application/rss+xml, application/xml, */*;q=0.1",
            })
            response = connection.getresponse()
            if response.status in (301, 302, 303, 307, 308):
                location = response.headers.get("Location")
                if not location:
                    raise ValueError("The site returned an empty redirect.")
                url = urllib.parse.urljoin(url, location)
                continue
            if response.status != 200:
                raise ValueError(f"The site returned HTTP {response.status}.")
            mime = response.headers.get_content_type()
            if mime not in ("text/html", "application/xhtml+xml", "text/plain", "text/xml", "application/xml", "application/rss+xml"):
                raise ValueError("This web tool supports HTML, plain text, and XML pages.")
            data = response.read(MAX_BYTES)
            charset = response.headers.get_content_charset() or "utf-8"
            try:
                text = data.decode(charset, errors="replace")
            except LookupError:
                text = data.decode("utf-8", errors="replace")
            return url, mime, text
        finally:
            connection.close()
    raise ValueError("The site redirected too many times.")


class PageText(HTMLParser):
    skipped_tags = {"script", "style", "noscript", "svg", "template", "nav", "footer"}
    block_tags = {"article", "div", "section", "p", "li", "br", "tr", "h1", "h2", "h3", "h4", "title"}

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.parts = []
        self.skipping = None

    def handle_starttag(self, tag, attrs):
        if self.skipping is None:
            if tag in self.skipped_tags:
                self.skipping = tag
            elif tag in self.block_tags:
                self.parts.append("\n")

    def handle_endtag(self, tag):
        if tag == self.skipping:
            self.skipping = None
        elif self.skipping is None and tag in self.block_tags:
            self.parts.append("\n")

    def handle_data(self, text):
        if self.skipping is None:
            self.parts.append(text)

    def text(self):
        return "\n".join(line for raw in "".join(self.parts).splitlines() if (line := " ".join(raw.split())))


def fetch_page(url):
    final_url, mime, body = public_get(url)
    if mime in ("text/html", "application/xhtml+xml"):
        page = PageText()
        page.feed(body)
        body = page.text()
    return f"Source: {final_url}\n\n{body.strip()[:MAX_TEXT]}"


def search(query):
    query = query.strip()
    if not query or len(query) > 300:
        raise ValueError("Enter a search query of 1–300 characters.")
    url = "https://www.bing.com/search?" + urllib.parse.urlencode({"format": "rss", "q": query})
    _, _, body = public_get(url)
    if re.search(r"<!\s*(?:DOCTYPE|ENTITY)\b", body, re.I):
        raise ValueError("The search provider returned an unexpected document.")
    try:
        items = ET.fromstring(body).findall("./channel/item")
    except ET.ParseError as error:
        raise ValueError("The search provider did not return results. Try again or open a URL directly.") from error
    results = []
    for item in items:
        link = item.findtext("link", "").strip()
        if not link.startswith(("http://", "https://")):
            continue
        results.append({
            "title": item.findtext("title", "")[:300],
            "url": link,
            "snippet": item.findtext("description", "")[:500],
        })
        if len(results) == 6:
            break
    return json.dumps(results, ensure_ascii=False)
