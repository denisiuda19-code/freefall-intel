"""Instant commands in Spanish (src/freefall/instant_es.py)."""

import asyncio

import pytest

from freefall import instant, instant_es


def m(text, app="Google Chrome"):
    return instant.match(text, platform="macos", app=app)


@pytest.mark.parametrize(
    "text,song",
    [
        ("abre chrome pon youtube y pon una canción de the weeknd", "the weeknd"),
        ("Jarvis, pon una canción de The Weeknd", "The Weeknd"),
        ("reproduce Blinding Lights en YouTube", "Blinding Lights"),
        ("abre chrome, entra en youtube y reproduce starboy", "starboy"),
        ("quiero escuchar bad bunny", "bad bunny"),
    ],
)
def test_songs_play_on_youtube(text, song):
    assert m(text) == instant.Intent("youtube", text=song)


@pytest.mark.parametrize(
    "text,kind,value",
    [
        ("abre chrome", "open", "Google Chrome"),
        ("Jarvis abre spotify por favor", "open", "Spotify"),
        ("abre la calculadora", "open", "Calculator"),
        ("abre youtube", "open", "https://www.youtube.com"),
        ("busca recetas de paella en google", "open", "https://www.google.com/search?q=recetas+de+paella"),
        ("escribe 'hola mundo'", "type", "hola mundo"),
    ],
)
def test_open_search_and_type(text, kind, value):
    got = m(text)
    assert got is not None and got.kind == kind and got.text == value


@pytest.mark.parametrize(
    "text,dy", [("baja", 360), ("sube", -360), ("sube un poco", -120), ("baja mucho", 960)]
)
def test_scrolls(text, dy):
    got = m(text)
    assert got is not None and got.kind == "scroll" and got.dy == dy


@pytest.mark.parametrize(
    "text,keys",
    [("siguiente pestaña", ("control", "tab")), ("cierra la pestaña", ("cmd", "w")), ("pulsa intro", ("return",))],
)
def test_keys(text, keys):
    got = m(text)
    assert got is not None and got.kind == "press" and got.keys == keys


@pytest.mark.parametrize(
    "text",
    [
        "abre chrome y escribe un correo a Ana",
        "sube el volumen",
        "pon el volumen al máximo",
        "pon despacito",
        "play 2048 until the score passes 100",
        "abre chrome, pon una canción de Queen y luego otra de ABBA",
        "x" * 2000,
    ],
)
def test_everything_else_goes_to_the_model(text):
    assert m(text) is None


def test_youtube_url_falls_back_to_the_results_page(monkeypatch):
    import httpx

    class Broken:
        def __init__(self, *a, **k):
            pass

        async def __aenter__(self):
            raise httpx.ConnectError("offline")

        async def __aexit__(self, *a):
            return False

    monkeypatch.setattr(httpx, "AsyncClient", Broken)
    url = asyncio.run(instant_es.youtube_url("the weeknd"))
    assert url == "https://www.youtube.com/results?search_query=the+weeknd"
