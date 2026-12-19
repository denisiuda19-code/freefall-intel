"""Instant commands in Spanish (freefall-intel): common requests that run
without a model call, so they feel immediate.

Two kinds:

- Spanish phrasings of the English instant grammar (instant.py): "abre
  chrome", "baja", "sube un poco", "siguiente pestaña", "haz clic",
  "escribe 'hola'", "pulsa intro". `to_english` rewrites them, and
  instant.match then handles them exactly like the English phrase.
- Media and web shortcuts that open a link: "pon una canción de The Weeknd",
  "reproduce Blinding Lights en YouTube", "abre chrome, pon youtube y pon
  una canción de the weeknd" (YouTube: the first video, see youtube_url),
  "busca recetas de paella en google".

Anything else, including a phrase with a part these do not understand
("abre chrome y escribe un correo a Ana"), goes to the model as before.
"""

from __future__ import annotations

import re
import unicodedata
from urllib.parse import quote_plus

# A wake word or politeness around the request.
_LEAD = re.compile(
    r"^(?:(?:hey|oye|ey|hola)\s+)?(?:jarvis|yarvis|jarbis|harvis)[,.:!\s]+"
    r"|^(?:oye|ey|por\s+favor|porfa|venga|vale)[,\s]+"
    r"|^(?:(?:me\s+)?puedes|podr[ií]as|quiero\s+que|necesito\s+que)\s+",
    re.I,
)
_TRAIL = re.compile(r"[,\s]+(?:por\s+favor|porfa|gracias)$", re.I)

# Common app names said in Spanish (or loosely) -> the name macOS knows.
APPS = {
    "chrome": "Google Chrome",
    "google chrome": "Google Chrome",
    "el chrome": "Google Chrome",
    "navegador": "Google Chrome",
    "el navegador": "Google Chrome",
    "safari": "Safari",
    "firefox": "Firefox",
    "spotify": "Spotify",
    "whatsapp": "WhatsApp",
    "telegram": "Telegram",
    "discord": "Discord",
    "finder": "Finder",
    "notas": "Notes",
    "las notas": "Notes",
    "calculadora": "Calculator",
    "la calculadora": "Calculator",
    "calendario": "Calendar",
    "el calendario": "Calendar",
    "correo": "Mail",
    "el correo": "Mail",
    "mail": "Mail",
    "mensajes": "Messages",
    "fotos": "Photos",
    "música": "Music",
    "la música": "Music",
    "apple music": "Music",
    "terminal": "Terminal",
    "la terminal": "Terminal",
    "ajustes": "System Settings",
    "los ajustes": "System Settings",
    "configuración": "System Settings",
    "la configuración": "System Settings",
    "preferencias del sistema": "System Settings",
    "ajustes del sistema": "System Settings",
    "app store": "App Store",
    "la app store": "App Store",
    "textedit": "TextEdit",
    "vista previa": "Preview",
    "recordatorios": "Reminders",
    "contactos": "Contacts",
    "facetime": "FaceTime",
    "mapas": "Maps",
    "word": "Microsoft Word",
    "excel": "Microsoft Excel",
    "powerpoint": "Microsoft PowerPoint",
    "zoom": "zoom.us",
    "vscode": "Visual Studio Code",
    "visual studio code": "Visual Studio Code",
}
# Websites said by name -> address.
SITES = {
    "youtube": "https://www.youtube.com",
    "google": "https://www.google.com",
    "gmail": "https://mail.google.com",
    "netflix": "https://www.netflix.com",
    "twitter": "https://x.com",
    "x": "https://x.com",
    "instagram": "https://www.instagram.com",
    "facebook": "https://www.facebook.com",
    "tiktok": "https://www.tiktok.com",
    "amazon": "https://www.amazon.es",
    "wikipedia": "https://es.wikipedia.org",
    "chatgpt": "https://chatgpt.com",
    "twitch": "https://www.twitch.tv",
    "linkedin": "https://www.linkedin.com",
    "google maps": "https://www.google.com/maps",
    "el tiempo": "https://www.google.com/search?q=el+tiempo",
}
BROWSERS = {"google chrome", "chrome", "el chrome", "navegador", "el navegador", "safari", "firefox"}

_OPEN_VERB = r"(?:abre|abrir|[aá]breme|abreme|lanza|inicia|ejecuta|entra\s+(?:en|a)|ve\s+a|vete\s+a|pon)"
_OPEN = re.compile(rf"^{_OPEN_VERB}\s+(?:el\s+|la\s+|los\s+|las\s+)?(?:app\s+(?:de\s+)?|aplicaci[oó]n\s+(?:de\s+)?|programa\s+)?(.+)$", re.I)
_PLAY = re.compile(
    r"^(?:pon(?:me)?|reproduce|reprod[uú]ceme|toca|tocame|t[oó]came|escuchar|quiero\s+(?:escuchar|o[ií]r|ver)|play|ponme\s+a)\s+"
    r"(?:(?:una|la|el|un|algo|alguna|algún|algun|unas|unos|las|los)\s+)?"
    r"(?:(?:canci[oó]n|canciones|m[uú]sica|tema|temas|temazo|v[ií]deo|v[ií]deos|disco|[aá]lbum|playlist|lista)\s+)?"
    r"(?:(?:de|del|de\s+la|de\s+los|de\s+las)\s+)?(.+?)(?:\s+(?:en|por)\s+youtube)?$",
    re.I,
)
_PLAY_HINT = re.compile(
    r"\b(?:youtube|canci[oó]n|canciones|m[uú]sica|tema|temazo|v[ií]deo|disco|[aá]lbum|playlist)\b"
    r"|^(?:reproduce|reprod[uú]ceme|toca|t[oó]came|play|quiero\s+escuchar)\b",
    re.I,
)
_YT_SEARCH = re.compile(r"^busca(?:r|me)?\s+(.+?)\s+en\s+youtube$", re.I)
_WEB_SEARCH = re.compile(r"^(?:busca(?:r|me)?|googlea|investiga)\s+(.+?)\s+en\s+(?:google|internet|la\s+web)$", re.I)
_SPLIT = re.compile(
    r"\s*(?:,|;|\by\s+luego\b|\by\s+despu[eé]s\b|\bluego\b|\bdespu[eé]s\b|\by\b)\s*"
    r"|\s+(?=(?:pon(?:me)?|reproduce|abre|[aá]breme|toca|entra|ve)\s)",
    re.I,
)

# Spanish phrasing -> the English instant command instant.match knows.
_SIMPLE = {
    r"baja|bajar|abajo|ve\s+abajo|despl[aá]zate\s+(?:hacia\s+)?abajo|scroll\s+abajo|baja\s+la\s+p[aá]gina": "scroll down",
    r"baja\s+un\s+poco|baja\s+un\s+poquito": "scroll down a little",
    r"baja\s+mucho|baja\s+m[aá]s": "scroll down a lot",
    r"sube|subir|arriba|ve\s+arriba|despl[aá]zate\s+(?:hacia\s+)?arriba|scroll\s+arriba|sube\s+la\s+p[aá]gina": "scroll up",
    r"sube\s+un\s+poco|sube\s+un\s+poquito": "scroll up a little",
    r"sube\s+mucho|sube\s+m[aá]s": "scroll up a lot",
    r"baja\s+una\s+p[aá]gina|p[aá]gina\s+abajo|avanza\s+p[aá]gina|siguiente\s+p[aá]gina": "page down",
    r"sube\s+una\s+p[aá]gina|p[aá]gina\s+arriba": "page up",
    r"(?:otra\s+vez|de\s+nuevo|m[aá]s|sigue|contin[uú]a)": "again",
    r"un\s+poco\s+m[aá]s|un\s+poquito\s+m[aá]s": "a little more",
    r"(?:(?:ve|ir|pasa)\s+a\s+(?:la\s+)?)?(?:siguiente\s+pesta[nñ]a|pesta[nñ]a\s+siguiente)": "next tab",
    r"(?:(?:ve|ir|pasa)\s+a\s+(?:la\s+)?)?(?:pesta[nñ]a\s+anterior|anterior\s+pesta[nñ]a)": "previous tab",
    r"ampl[ií]a|acerca|haz\s+zoom|m[aá]s\s+grande|aumenta\s+(?:el\s+)?zoom": "zoom in",
    r"aleja|reduce|m[aá]s\s+peque[nñ]o|disminuye\s+(?:el\s+)?zoom|quita\s+zoom": "zoom out",
    r"(?:haz\s+)?(?:clic|click)(?:\s+aqu[ií]|\s+ah[ií])?|pincha(?:\s+aqu[ií]|\s+ah[ií])?|pulsa\s+aqu[ií]": "click",
    r"(?:haz\s+)?doble\s+(?:clic|click)(?:\s+aqu[ií]|\s+ah[ií])?": "double click",
    r"(?:haz\s+)?(?:clic|click)\s+derecho(?:\s+aqu[ií]|\s+ah[ií])?|bot[oó]n\s+derecho": "right click",
    r"cierra\s+(?:la\s+|esta\s+)?pesta[nñ]a": "press cmd+w",
    r"cierra\s+(?:la\s+|esta\s+)?ventana": "press cmd+w",
    r"pantalla\s+completa": "press cmd+control+f",
    r"copia(?:\s+eso|\s+esto)?": "press cmd+c",
    r"pega(?:\s+eso|\s+esto|\s+aqu[ií])?": "press cmd+v",
    r"selecciona\s+todo": "press cmd+a",
    r"guarda(?:\s+(?:el\s+)?archivo)?": "press cmd+s",
}
_SIMPLE_RX = [(re.compile(f"^(?:{rx})$", re.I), en) for rx, en in _SIMPLE.items()]
_KEYS_ES = {
    "intro": "enter",
    "enter": "enter",
    "entrar": "enter",
    "escape": "escape",
    "esc": "escape",
    "espacio": "space",
    "borrar": "delete",
    "suprimir": "forwarddelete",
    "tabulador": "tab",
    "tab": "tab",
    "arriba": "up",
    "abajo": "down",
    "izquierda": "left",
    "derecha": "right",
    "comando": "cmd",
    "control": "control",
    "opción": "option",
    "opcion": "option",
    "mayúsculas": "shift",
    "mayusculas": "shift",
}


MAX_CHARS = 300  # longer than any spoken command: the model takes it


def _norm(text: str) -> str:
    if len(text) > MAX_CHARS * 4:
        return ""
    s = re.sub(r"\s+", " ", unicodedata.normalize("NFC", text)).strip()
    if len(s) > MAX_CHARS:
        return ""
    for _ in range(3):
        s = _LEAD.sub("", s).strip()
    s = _TRAIL.sub("", s)
    s = s.strip(" .!¡¿?").strip()
    return re.sub(r"\s+", " ", s)


def _app_or_site(name: str) -> str | None:
    """What `name` opens: an app name, a link, or None."""
    n = name.lower().strip()
    if n in SITES:
        return SITES[n]
    if n in APPS:
        return APPS[n]
    return None


def youtube_query(text: str) -> str | None:
    """The song or video to play, when `text` asks to play something (alone,
    or after opening a browser or YouTube), else None."""
    s = _norm(text)
    if not s or not _PLAY_HINT.search(s):
        return None
    parts = [p for p in _SPLIT.split(s) if p]
    query = None
    for p in parts:
        m = _PLAY.match(p)
        if m:
            q = m.group(1).strip()
            if q.lower() in ("youtube", "el youtube", "música", "musica", "algo"):
                continue  # "pon youtube": open it, the song comes in another part
            if query is not None:
                return None  # two songs: the model decides
            query = q
            continue
        o = _OPEN.match(p)
        if o and (o.group(1).lower() in BROWSERS or o.group(1).lower() in ("youtube", "el youtube")):
            continue
        return None  # a part that is neither: the model plans it all
    if not query or len(query) > 120:
        return None
    return query


def search_url(text: str) -> str | None:
    """A web or YouTube search page for "busca X en google / youtube"."""
    s = _norm(text)
    if m := _YT_SEARCH.match(s):
        return "https://www.youtube.com/results?search_query=" + quote_plus(m.group(1))
    if m := _WEB_SEARCH.match(s):
        return "https://www.google.com/search?q=" + quote_plus(m.group(1))
    return None


def to_english(text: str) -> str | None:
    """The English instant command for a Spanish phrase, or None."""
    s = _norm(text)
    if not s:
        return None
    low = s.lower()
    for rx, en in _SIMPLE_RX:
        if rx.match(low):
            return en
    if m := re.match(r"^(?:escribe|teclea|pon\s+el\s+texto)\s+(.+)$", s, re.I):
        body = m.group(1).strip()
        if body[:1] in "\"'“«" and len(body) >= 2:
            body = body[1:-1]
        if '"' in body:
            return None
        return f'type "{body}"'
    if m := re.match(r"^(?:pulsa|presiona|aprieta|dale\s+a)\s+(?:la\s+tecla\s+|el\s+)?(.+)$", low):
        words = [_KEYS_ES.get(w, w) for w in re.split(r"\s*(?:\+|\s)\s*", m.group(1)) if w and w not in ("y", "más", "mas")]
        if 1 <= len(words) <= 4:
            return "press " + "+".join(words)
        return None
    if m := _OPEN.match(s):
        name = m.group(1).strip()
        if _SPLIT.search(name):
            return None  # "abre chrome y ...": the model plans it
        target = _app_or_site(name)
        if target is not None:
            return f'open "{target}"' if target.startswith("http") else f"open {target}"
        if re.match(r"^pon\b", low):
            return None  # "pon X" is not an app to open
        if len(name.split()) <= 3 and re.fullmatch(r"[\w .'&+-]+", name):
            return f"open {name}"
    return None


_VIDEO_ID = re.compile(r'"videoId":"([A-Za-z0-9_-]{11})"')


async def youtube_url(query: str, timeout: float = 3.0) -> str:
    """The first YouTube video for `query` (it starts playing when opened),
    or the search results page when YouTube cannot be asked in time.
    Sends YouTube only the query, as opening the results page would."""
    results = "https://www.youtube.com/results?search_query=" + quote_plus(query)
    try:
        import httpx

        async with httpx.AsyncClient(timeout=timeout, follow_redirects=False) as client:
            r = await client.get(
                results,
                headers={
                    "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 "
                    "(KHTML, like Gecko) Chrome/131.0 Safari/537.36",
                    "Accept-Language": "es-ES,es;q=0.9,en;q=0.8",
                },
                cookies={"CONSENT": "YES+1", "SOCS": "CAI"},
            )
        if r.status_code == 200 and (m := _VIDEO_ID.search(r.text)):
            return f"https://www.youtube.com/watch?v={m.group(1)}"
    except Exception:  # noqa: BLE001 (any failure: the results page still works)
        pass
    return results
