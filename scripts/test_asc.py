# /// script
# requires-python = ">=3.12"
# dependencies = ["pyjwt[crypto]>=2.8", "pytest>=8"]
# ///
"""Run with: uv run --script scripts/test_asc.py"""

import io
import json
import sys
from pathlib import Path

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

sys.path.insert(0, str(Path(__file__).resolve().parent))
import asc  # noqa: E402


class FakeResponse(io.BytesIO):
    status = 200

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        return False


VERSION_ITEM = {"id": "item1", "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": "ver1"}}}}


def fake_api(
    calls, existing_version, earlier_versions=True, open_items=None, bodies=None, current=None, pulled=False, placeholder=False,
    old_checksum="old", delivery="COMPLETE", parts=None, info_state="PREPARE_FOR_SUBMISSION",
):
    def urlopen(request, timeout):
        path = request.full_url.removeprefix(asc.API)
        calls.append((request.get_method(), path))
        if path == "/v1/reviewSubmissionItems/item1":
            open_items.clear()
        if bodies is not None and request.data and "signed" not in path:
            bodies.append((request.get_method(), path, json.loads(request.data)))
        if path.startswith("/v1/apps?"):
            body = {"data": [{"id": "app1"}]}
        elif "/appStoreVersions?" in path:
            state = "READY_FOR_SALE" if existing_version == "released" else "PREPARE_FOR_SUBMISSION"
            version = {"id": "ver1", "attributes": {"versionString": "1.2.0", "appStoreState": state}}
            body = {"data": [version] if existing_version else []}
            if earlier_versions and "versionString" not in path:
                earlier = {"id": "ver0", "attributes": {"versionString": "1.1.1", "appStoreState": "READY_FOR_SALE"}}
                body["data"].append(earlier)
            if placeholder and "versionString" not in path:
                body["data"].append({"id": "ver8", "attributes": {"versionString": "1.0", "appStoreState": "PREPARE_FOR_SUBMISSION"}})
            if pulled and "versionString" not in path:
                body["data"].append({"id": "ver9", "attributes": {"versionString": "1.1.9", "appVersionState": "DEVELOPER_REJECTED"}})
        elif "appStoreVersionLocalizations?" in path:
            body = {"data": [{"id": "loc1", "attributes": {"locale": "en-US", **(current or {})}}]}
        elif "/appScreenshotSets?" in path:
            body = {"data": [{"id": "set1"}] if "/loc1/" in path else []}
        elif "/appScreenshots?" in path:
            uploaded = [p for m, p in calls if m == "PATCH" and p.startswith("/v1/appScreenshots/shot")]
            shots = [("old1", old_checksum)] + [(p.rsplit("/", 1)[1], None) for p in uploaded]
            body = {"data": [{"id": shot, "attributes": {"sourceFileChecksum": checksum, "assetDeliveryState": {"state": delivery}}}
                             for shot, checksum in shots]}
        elif path == "/v1/appScreenshots":
            number = sum(call == ("POST", path) for call in calls)
            operations = [{"method": "PUT", "url": f"{asc.API}/signed-secret?part={n}", "offset": n * 3, "length": 3,
                           "requestHeaders": [{"name": "Content-Type", "value": "image/png"}]} for n in range(2)]
            body = {"data": {"id": f"shot{number}", "attributes": {"uploadOperations": operations}}}
        elif path.startswith("/signed-secret"):
            parts.append(request.data)
            body = {}
        elif path.startswith("/v1/apps/app1/appInfos"):
            body = {"data": [{"id": "info0", "attributes": {"state": "READY_FOR_DISTRIBUTION"}},
                             {"id": "info1", "attributes": {"state": info_state}}]}
        elif "appInfoLocalizations?" in path:
            body = {"data": [{"id": "infoloc1", "attributes": {"locale": "en-US"}}]}
        elif path.startswith("/v1/builds?"):
            body = {"data": [{"id": "build1", "attributes": {"processingState": "VALID"}}]}
        elif path.startswith("/v1/reviewSubmissions?"):
            body = {"data": [{"id": "sub1"}] if open_items is not None else []}
        elif path.startswith("/v1/reviewSubmissions/sub1/items?"):
            body = {"data": open_items}
        else:
            body = {"data": {"id": "new1", "attributes": {}}}
        return FakeResponse(json.dumps(body).encode())

    return urlopen


@pytest.fixture
def metadata(tmp_path, monkeypatch):
    directory = tmp_path / "metadata"
    (directory / "locales").mkdir(parents=True)
    for locale in ("en-US", "ru"):
        page = {"name": "Folderframe", "subtitle": "Sub " + locale, "description": "Text", "keywords": "a,b", "promotionalText": "Promo " + locale}
        (directory / "locales" / f"{locale}.json").write_text(json.dumps(page))
    (directory / "whats-new.json").write_text(json.dumps({"version": "1.2.0", "notes": {"ru": "Заметки"}}))
    monkeypatch.setattr(asc, "METADATA", directory)
    return directory


@pytest.fixture
def client_factory(tmp_path):
    key = ec.generate_private_key(ec.SECP256R1())
    pem = key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
    )
    path = tmp_path / "AuthKey_TEST.p8"
    path.write_bytes(pem)
    return lambda dry_run: asc.Client("TEST", "issuer", path, dry_run)


@pytest.fixture
def frames(tmp_path):
    folder = tmp_path / "frames"
    (folder / "en-US").mkdir(parents=True)
    (folder / "en-US" / "01-library.png").write_bytes(b"abcdef")
    (folder / "en-US" / "02-folder.png").write_bytes(b"ghijkl")
    return folder


@pytest.mark.parametrize("existing_version", [True, False])
def test_dry_run_sends_only_reads(monkeypatch, metadata, frames, client_factory, existing_version):
    calls = []
    monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, existing_version))
    asc.release(client_factory(True), "1.2.0", "4", "Notes", submit=True, timeout=1, screenshots=frames)
    assert calls and all(method == "GET" for method, _ in calls)


def test_submit_flag_controls_sending(monkeypatch, metadata, client_factory):
    for submit in (False, True):
        calls = []
        monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, True))
        asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=submit, timeout=1)
        sent = ("PATCH", "/v1/reviewSubmissions/new1") in calls
        assert sent == submit
        assert ("PATCH", "/v1/appStoreVersions/ver1/relationships/build") in calls


@pytest.mark.parametrize(("earlier_versions", "placeholder"), [(True, False), (False, False), (False, True)])
def test_whats_new_only_after_first_version(monkeypatch, metadata, client_factory, earlier_versions, placeholder):
    # The placeholder is the unreleased 1.0 App Store Connect creates with the app record.
    calls, bodies = [], []
    api = fake_api(calls, True, earlier_versions, bodies=bodies, placeholder=placeholder)
    monkeypatch.setattr(asc.urllib.request, "urlopen", api)
    asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=False, timeout=1)
    pages = {
        body["data"]["attributes"].get("locale", "en-US"): body["data"]["attributes"]
        for method, path, body in bodies
        if "appStoreVersionLocalizations" in path
    }
    assert set(pages) == {"en-US", "ru"}
    assert {locale: page["promotionalText"] for locale, page in pages.items()} == {"en-US": "Promo en-US", "ru": "Promo ru"}
    expected = {"en-US": "Notes", "ru": "Заметки"} if earlier_versions else {"en-US": None, "ru": None}
    assert {locale: page.get("whatsNew") for locale, page in pages.items()} == expected


def test_every_locale_is_written(monkeypatch, metadata, client_factory):
    calls, bodies = [], []
    monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, True, bodies=bodies))
    asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=False, timeout=1)
    assert ("PATCH", "/v1/appStoreVersionLocalizations/loc1") in calls
    assert ("PATCH", "/v1/appInfoLocalizations/infoloc1") in calls
    created = {
        (path, body["data"]["attributes"]["locale"])
        for method, path, body in bodies
        if method == "POST" and path.endswith("Localizations")
    }
    assert ("/v1/appStoreVersionLocalizations", "ru") in created
    assert ("/v1/appInfoLocalizations", "ru") in created
    info = next(b for m, p, b in bodies if m == "POST" and p == "/v1/appInfoLocalizations")
    assert info["data"]["relationships"]["appInfo"]["data"]["id"] == "info1"
    assert info["data"]["attributes"]["subtitle"] == "Sub ru"


def test_unchanged_locale_is_not_rewritten(monkeypatch, metadata, client_factory):
    current = {
        "description": "Text",
        "keywords": "a,b",
        "whatsNew": "Notes",
        "promotionalText": "Promo en-US",
        "supportUrl": asc.SUPPORT_URL,
        "marketingUrl": asc.MARKETING_URL,
    }
    calls = []
    monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, True, current=current))
    asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=False, timeout=1)
    assert ("PATCH", "/v1/appStoreVersionLocalizations/loc1") not in calls
    assert ("POST", "/v1/appStoreVersionLocalizations") in calls


@pytest.mark.parametrize(
    ("relpath", "updates"),
    [
        pytest.param("whats-new.json", {"version": "1.1.0", "notes": {"ru": "x"}}, id="stale notes"),
        pytest.param("whats-new.json", {"notes": {}}, id="missing notes"),
        pytest.param("locales/ru.json", {"subtitle": "x" * 31}, id="long subtitle"),
        pytest.param("locales/ru.json", {"promotionalText": "x" * 171}, id="long promo"),
        pytest.param("locales/ru.json", {"promotionalText": None}, id="missing promo"),
    ],
)
def test_bad_metadata_is_refused_before_writing(monkeypatch, metadata, client_factory, relpath, updates):
    path = metadata / relpath
    data = {k: v for k, v in (json.loads(path.read_text()) | updates).items() if v is not None}
    path.write_text(json.dumps(data))
    calls = []
    monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, True))
    with pytest.raises(asc.ASCError):
        asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=True, timeout=1)
    assert all(method == "GET" for method, _ in calls)


def test_repository_metadata_is_valid():
    notes = json.loads((asc.METADATA / "whats-new.json").read_text())
    pages = asc.load_pages(asc.METADATA, notes["version"], "Notes")
    assert pages["en-US"]["name"] == "Folderframe: MKV Video Player"
    assert pages["en-US"]["subtitle"] == "All formats, no ads, iCloud"
    others = [page for locale, page in pages.items() if locale != "en-US"]
    assert others and all(page["name"].split(":")[0] == "Folderframe" for page in others)


def test_screenshots_replace_the_old_ones(monkeypatch, metadata, frames, client_factory, caplog):
    calls, bodies, parts = [], [], []
    monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, True, bodies=bodies, parts=parts))
    caplog.set_level("INFO")
    asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=True, timeout=1, screenshots=frames)
    assert parts == [b"abc", b"def", b"ghi", b"jkl"]
    last_upload = calls.index(("PATCH", "/v1/appScreenshots/shot2"))
    order = calls.index(("PATCH", "/v1/appScreenshotSets/set1/relationships/appScreenshots"))
    assert last_upload < calls.index(("DELETE", "/v1/appScreenshots/old1")) < order
    assert order < calls.index(("PATCH", "/v1/reviewSubmissions/new1"))
    body = next(b for m, p, b in bodies if p.endswith("relationships/appScreenshots"))
    assert [shot["id"] for shot in body["data"]] == ["shot1", "shot2"]
    assert "signed-secret" not in caplog.text


def test_failed_screenshots_keep_the_old_ones(monkeypatch, metadata, frames, client_factory):
    calls = []
    monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, True, delivery="FAILED", parts=[]))
    with pytest.raises(asc.ASCError, match="not processed"):
        asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=True, timeout=1, screenshots=frames)
    assert not any(method == "DELETE" for method, _ in calls)
    assert ("PATCH", "/v1/reviewSubmissions/new1") not in calls


def test_unchanged_screenshots_are_not_uploaded(monkeypatch, metadata, frames, client_factory):
    (frames / "en-US" / "02-folder.png").unlink()
    calls = []
    checksum = "e80b5017098950fc58aad83c8c14978e"  # MD5 of b"abcdef"
    monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, True, old_checksum=checksum))
    asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=False, timeout=1, screenshots=frames)
    assert ("POST", "/v1/appScreenshots") not in calls


@pytest.mark.parametrize("has_version", [True, False])
def test_reused_submission_gets_the_version(monkeypatch, metadata, client_factory, has_version):
    calls = []
    monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, True, open_items=[VERSION_ITEM] if has_version else []))
    asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=True, timeout=1)
    added = ("POST", "/v1/reviewSubmissionItems") in calls
    assert added == (not has_version)
    assert ("POST", "/v1/reviewSubmissions") not in calls
    assert ("PATCH", "/v1/reviewSubmissions/sub1") in calls


def test_prepared_submission_can_be_finished_later(monkeypatch, metadata, frames, client_factory):
    calls = []
    api = fake_api(calls, True, open_items=[VERSION_ITEM], parts=[], info_state="READY_FOR_REVIEW")
    monkeypatch.setattr(asc.urllib.request, "urlopen", api)
    asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=True, timeout=1, screenshots=frames)
    assert ("PATCH", "/v1/appInfoLocalizations/infoloc1") in calls
    # The version leaves the submission for the new screenshots and comes back before it is sent.
    order = [
        calls.index(("DELETE", "/v1/reviewSubmissionItems/item1")),
        calls.index(("POST", "/v1/appScreenshots")),
        calls.index(("POST", "/v1/reviewSubmissionItems")),
        calls.index(("PATCH", "/v1/reviewSubmissions/sub1")),
    ]
    assert order == sorted(order)


@pytest.mark.parametrize("pulled", [True, False])
def test_pulled_version_takes_the_new_number(monkeypatch, metadata, client_factory, pulled):
    calls, bodies = [], []
    monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, False, bodies=bodies, pulled=pulled))
    asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=False, timeout=1)
    renamed = [b for m, p, b in bodies if (m, p) == ("PATCH", "/v1/appStoreVersions/ver9")]
    assert bool(renamed) == pulled
    assert (("POST", "/v1/appStoreVersions") in calls) == (not pulled)
    if pulled:
        assert renamed[0]["data"]["attributes"]["versionString"] == "1.2.0"


def test_released_version_is_refused(monkeypatch, metadata, client_factory):
    calls = []
    monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, "released"))
    with pytest.raises(asc.ASCError, match="already on the App Store"):
        asc.release(client_factory(False), "1.2.0", "4", "Notes", submit=True, timeout=1)
    assert all(method == "GET" for method, _ in calls)


def test_token_never_logged(monkeypatch, client_factory, caplog):
    calls = []
    monkeypatch.setattr(asc.urllib.request, "urlopen", fake_api(calls, True))
    client = client_factory(False)
    caplog.set_level("INFO")
    asc.check(client)
    assert "Bearer" not in caplog.text and "BEGIN" not in caplog.text


if __name__ == "__main__":
    sys.exit(pytest.main([__file__, "-q"]))
