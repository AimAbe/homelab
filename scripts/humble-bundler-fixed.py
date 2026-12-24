"""humble-bundler (pinned cc0eb139) with two workarounds.

1. Humble's pages give "No Content" items `"downloads": "$undefined"` instead of
   a list, which crashes parse_bundle() and ends the whole run.
2. Humble often rejects requests for download links ("Signed url request was not
   accepted"), above all for big bundles. Upstream tries twice, then skips the
   bundle. Ask for 50 items at a time and retry each batch more often.

Run with the pipx venv's python; takes the same arguments as humble-bundler.
See docs/phases/22-audiobookshelf.md.
"""
import sys
import time

import requests
from humble_bundler import cli, client

_get_bundle = client.HumbleClient._get_bundle


def _get_bundle_fixed(self, bundle_id):
    library_item, html = _get_bundle(self, bundle_id)
    entitlements = library_item.get("entitlements")
    if isinstance(entitlements, dict):
        for item in entitlements.get("downloads") or []:
            if isinstance(item, dict) and not isinstance(item.get("downloads"), list):
                item["downloads"] = []
    return library_item, html


client.HumbleClient._get_bundle = _get_bundle_fixed

BATCH = 50
ATTEMPTS = 6
_get_signed_urls = client.HumbleClient._get_signed_urls


def _get_signed_urls_patiently(self, bundle_id, bundle_html, ids):
    for attempt in range(ATTEMPTS):
        try:
            return _get_signed_urls(self, bundle_id, bundle_html, ids)
        except (client.SignedUrlError, requests.RequestException):
            if attempt + 1 == ATTEMPTS:
                raise
            time.sleep(min(5 * 2**attempt, 60))


def _get_signed_urls_batched(self, bundle_id, bundle_html, entitlement_ids):
    merged = {}
    for i in range(0, len(entitlement_ids), BATCH):
        part = _get_signed_urls_patiently(
            self, bundle_id, bundle_html, entitlement_ids[i : i + BATCH]
        )
        for key, files in part.items():
            merged.setdefault(key, {}).update(files)
    return merged


client.HumbleClient._get_signed_urls = _get_signed_urls_batched

if __name__ == "__main__":
    sys.exit(cli.cli())
