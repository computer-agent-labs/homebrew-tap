"""bin/bump-dew against feeds and zips signed with a throwaway key: it moves the cask only for a release whose feed and
zip both verify, and refuses anything else.

    python3 -m unittest discover tests      # needs OpenSSL 3 (see bin/bump-dew)
"""
import base64
import importlib.machinery
import importlib.util
import os
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
loader = importlib.machinery.SourceFileLoader("bump_dew", os.path.join(HERE, "..", "bin", "bump-dew"))
spec = importlib.util.spec_from_loader("bump_dew", loader)
bump = importlib.util.module_from_spec(spec)
loader.exec_module(bump)

# The tests start from each cask as it was before Intel's section (tests/fixtures: Apple silicon's lines only), so they
# don't change once the real casks have one; test_the_real_casks_* checks Casks/ itself, in whichever layout it has.
CASKS, FIXTURES = {}, {}
for token in ("dew", "dew@nightly"):
    with open(os.path.join(HERE, "..", "Casks", f"{token}.rb")) as f:
        CASKS[token] = f.read()
    with open(os.path.join(HERE, "fixtures", f"{token}.rb")) as f:
        FIXTURES[token] = f.read()
STABLE = "https://updates.dewbrowser.com/stable/appcast.xml"
BETA = "https://updates.dewbrowser.com/beta/appcast.xml"
INTEL_STABLE = "https://updates.dewbrowser.com/x86_64/stable/appcast.xml"


class BumpTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.ssl = bump.openssl()
        cls.keydir = tempfile.mkdtemp()
        cls.addClassCleanup(shutil.rmtree, cls.keydir)
        cls.key = os.path.join(cls.keydir, "key.pem")
        subprocess.run([cls.ssl, "genpkey", "-algorithm", "ed25519", "-out", cls.key], check=True)
        der = subprocess.run([cls.ssl, "pkey", "-in", cls.key, "-pubout", "-outform", "DER"],
                             check=True, capture_output=True).stdout
        cls.public = base64.b64encode(der[-32:]).decode()

    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.dir)
        self.cask = os.path.join(self.dir, "dew.rb")
        self.nightly = os.path.join(self.dir, "dew@nightly.rb")
        self.set_cask("0.0.10", 10)
        self.set_cask("0.0.10", 10, self.nightly)
        self.revision = {STABLE: 5, BETA: 5, INTEL_STABLE: 2}  # the next revision each fake feed is served at
        self.served = {}
        self.patches = {"PUBLIC_ED_KEY": self.public, "fetch": self.fake_fetch}
        self.saved = {k: getattr(bump, k) for k in self.patches}
        for k, v in self.patches.items():
            setattr(bump, k, v)

    def tearDown(self):
        for k, v in self.saved.items():
            setattr(bump, k, v)

    # Helpers

    def read_cask(self, path=None):
        with open(path or self.cask) as f:
            return f.read()

    def set_cask(self, short, build, path=None, revision=4):
        path = path or self.cask
        text = FIXTURES[os.path.basename(path)[:-3]]
        text = bump.re.sub(r"^(\s*# Feed revision )\d+", rf"\g<1>{revision}", text, count=1, flags=bump.re.M)
        text = bump.re.sub(r'^(\s*version ")[^"]*(")$', rf"\g<1>{short},{build}\g<2>", text, count=1, flags=bump.re.M)
        text = bump.re.sub(r'^(\s*sha256 ")[0-9a-f]{64}(")$', rf"\g<1>{'0' * 64}\g<2>", text, count=1, flags=bump.re.M)
        with open(path, "w") as f:
            f.write(text)

    def sign(self, data):
        path = os.path.join(self.dir, "tosign")
        with open(path, "wb") as f:
            f.write(data)
        sig = subprocess.run([self.ssl, "pkeyutl", "-sign", "-inkey", self.key, "-rawin", "-in", path],
                             check=True, capture_output=True).stdout
        return base64.b64encode(sig).decode()

    def release(self, short, build, *, zip_bytes=None, min_os="15.0", url=None, sign_zip=True, length=None, suffix=""):
        zip_bytes = zip_bytes if zip_bytes is not None else f"zip {short} {build}".encode()
        url = url or bump.ZIP_URL.format(short=short, build=build, suffix=suffix)
        self.served[url] = zip_bytes
        sig = self.sign(zip_bytes) if sign_zip else self.sign(b"something else")
        return (f'<item><title>{short}</title><sparkle:version>{build}</sparkle:version>'
                f'<sparkle:shortVersionString>{short}</sparkle:shortVersionString>'
                f'<sparkle:minimumSystemVersion>{min_os}</sparkle:minimumSystemVersion>'
                f'<enclosure url="{url}" length="{length if length is not None else len(zip_bytes)}" '
                f'type="application/octet-stream" sparkle:edSignature="{sig}"/></item>')

    def serve_feed(self, items, *, tamper=False, feed=STABLE, revision=None, channel=None, raw=None):
        """Serves a signed feed at `feed`, at the next revision unless `revision` says which."""
        if revision is None:
            revision = self.revision[feed]
            self.revision[feed] += 1
        channel = channel or bump.feed_channel(feed)
        body = (f'<?xml version="1.0" encoding="utf-8"?>\n<!-- dew-feed channel="{channel}" revision="{revision}" -->\n'
                '<rss version="2.0" '
                'xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>Dew</title>'
                + "".join(items) + "</channel></rss>\n").encode()
        if raw is not None:
            body = raw
        sig = self.sign(body)
        if tamper:
            body = body.replace(b"<title>Dew</title>", b"<title>Wed</title>")
        self.served[feed] = body + f"<!-- sparkle-signatures:\nedSignature: {sig}\nlength: {len(body)}\n-->\n".encode()

    def fake_fetch(self, url, dest=None, attempts=3, missing_ok=False):
        if url not in self.served:
            if missing_ok:
                return None
            raise bump.Refused(f"couldn't download {url}: 403")
        data = self.served[url]
        if dest is None:
            return data
        with open(dest, "wb") as f:
            f.write(data)
        return len(data), bump.hashlib.sha256(data).hexdigest()

    def run_bump(self, *extra):
        argv = bump.sys.argv
        bump.sys.argv = ["bump-dew", self.cask, *extra]
        try:
            return bump.main()
        finally:
            bump.sys.argv = argv

    def cask_version(self, path=None):
        _, short, build, _, _, _ = bump.read_cask(path or self.cask)
        return f"{short},{build}"

    def cask_revision(self, path=None):
        return bump.read_cask(path or self.cask)[5]

    # Tests

    def test_moves_to_the_newest_signed_release(self):
        self.serve_feed([self.release("0.0.11", 11), self.release("0.0.12", 12)])
        self.run_bump()
        self.assertEqual(self.cask_version(), "0.0.12,12")
        sha = bump.hashlib.sha256(self.served[bump.ZIP_URL.format(short="0.0.12", build=12, suffix="")]).hexdigest()
        self.assertIn(f'sha256 "{sha}"', self.read_cask())

    def test_dry_run_leaves_the_cask(self):
        self.serve_feed([self.release("0.0.12", 12)])
        before = self.read_cask()
        self.run_bump("--dry-run")
        self.assertEqual(self.read_cask(), before)

    def test_records_the_feed_revision_it_moved_at(self):
        self.serve_feed([self.release("0.0.12", 12)], revision=9)
        self.run_bump()
        self.assertEqual(self.cask_revision(), 9)

    def test_follows_a_pulled_build_back(self):
        # The cask's 0.0.12 was pulled: the feed's next revision falls back to the build before it.
        self.set_cask("0.0.12", 12, revision=7)
        self.serve_feed([self.release("0.0.11", 11)], revision=8)
        out = os.path.join(self.dir, "github-output")
        os.environ["GITHUB_OUTPUT"] = out
        self.addCleanup(os.environ.pop, "GITHUB_OUTPUT")
        self.run_bump()
        self.assertEqual(self.cask_version(), "0.0.11,11")
        self.assertEqual(self.cask_revision(), 8)
        with open(out) as f:
            self.assertIn("message=dew 0.0.11,11 (back from 0.0.12,12, pulled)\n", f.read())

    def test_up_to_date_leaves_the_cask_as_it_is(self):
        self.set_cask("0.0.12", 12, revision=7)
        before = self.read_cask()
        self.serve_feed([self.release("0.0.12", 12)], revision=7)
        self.run_bump()
        self.assertEqual(self.read_cask(), before)

    def test_up_to_date_at_a_newer_revision_records_it(self):
        # 0.0.13 went out at revision 8 and was pulled at 9 between two runs: revision 8 must not be accepted later.
        self.set_cask("0.0.12", 12, revision=7)
        before = self.read_cask()
        self.serve_feed([self.release("0.0.12", 12)], revision=9)
        self.assertEqual(bump.bump(self.ssl, self.cask, False), ("0.0.12,12 (feed revision 9)", None))
        self.assertEqual(self.cask_revision(), 9)
        self.assertEqual(self.read_cask().replace("revision 9", "revision 7"), before)
        self.assertIn("older than the cask's 9", self.refused([self.release("0.0.13", 13)], revision=8))

    def test_refuses_an_older_feed_served_again(self):
        self.set_cask("0.0.12", 12, revision=7)
        self.assertIn("older than the cask's 7", self.refused([self.release("0.0.11", 11)], revision=6))

    def test_refuses_another_build_at_the_casks_own_revision(self):
        self.set_cask("0.0.12", 12, revision=7)
        self.assertIn("came from it", self.refused([self.release("0.0.11", 11)], revision=7))

    def test_refuses_another_channels_feed(self):
        self.assertIn("it's the beta feed", self.refused([self.release("0.0.12", 12)], channel="beta"))

    def test_refuses_a_feed_without_a_revision(self):
        body = (b'<?xml version="1.0"?><rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">'
                b'<channel></channel></rss>\n')
        self.assertIn("no dew-feed", self.refused([], raw=body))

    def test_a_malformed_feed_doesnt_hold_back_the_others(self):
        self.serve_feed([], raw=b'<!-- dew-feed channel="stable" revision="9" -->\n<rss><channel><item>')
        self.serve_feed([self.release("0.0.14", 14)], feed=BETA)
        with self.assertRaises(bump.Refused):
            self.run_bump(self.nightly)
        self.assertEqual(self.cask_version(), "0.0.10,10")
        self.assertEqual(self.cask_version(self.nightly), "0.0.14,14")

    def test_skips_channel_items(self):
        item = self.release("0.0.13", 13).replace("<title>", "<sparkle:channel>beta</sparkle:channel><title>")
        self.serve_feed([self.release("0.0.12", 12), item])
        self.run_bump()
        self.assertEqual(self.cask_version(), "0.0.12,12")

    def test_each_cask_follows_its_own_feed(self):
        self.serve_feed([self.release("0.0.12", 12)])
        self.serve_feed([self.release("0.0.14", 14)], feed=BETA)
        out = os.path.join(self.dir, "github-output")
        os.environ["GITHUB_OUTPUT"] = out
        self.addCleanup(os.environ.pop, "GITHUB_OUTPUT")
        self.run_bump(self.nightly)
        self.assertEqual(self.cask_version(), "0.0.12,12")
        self.assertEqual(self.cask_version(self.nightly), "0.0.14,14")
        with open(out) as f:
            self.assertIn("message=dew 0.0.12,12, dew@nightly 0.0.14,14\n", f.read())

    def test_a_refused_cask_doesnt_hold_back_the_others(self):
        self.serve_feed([self.release("0.0.12", 12)], tamper=True)
        self.serve_feed([self.release("0.0.14", 14)], feed=BETA)
        with self.assertRaises(bump.Refused) as e:
            self.run_bump(self.nightly)
        self.assertIn("dew", str(e.exception))
        self.assertEqual(self.cask_version(), "0.0.10,10")
        self.assertEqual(self.cask_version(self.nightly), "0.0.14,14")

    def test_refuses_a_feed_outside_dews(self):
        text = self.read_cask().replace(STABLE, "https://example.com/appcast.xml")
        with open(self.cask, "w") as f:
            f.write(text)
        with self.assertRaises(bump.Refused) as e:
            bump.bump(self.ssl, self.cask, False)
        self.assertIn("isn't one of Dew's feeds", str(e.exception))

    def refused(self, items, tamper=False, **feed):
        self.serve_feed(items, tamper=tamper, **feed)
        before = self.read_cask()
        with self.assertRaises(bump.Refused) as e:
            bump.bump(self.ssl, self.cask, False)
        self.assertEqual(self.read_cask(), before)
        return str(e.exception)

    def test_refuses_a_feed_whose_signature_fails(self):
        self.assertIn("feed's signature", self.refused([self.release("0.0.12", 12)], tamper=True))

    def test_refuses_an_unsigned_feed(self):
        self.served[STABLE] = b"<rss></rss>"
        with self.assertRaises(bump.Refused):
            self.run_bump()

    def test_refuses_a_zip_whose_signature_fails(self):
        self.assertIn("zip's signature", self.refused([self.release("0.0.12", 12, sign_zip=False)]))

    def test_refuses_a_zip_of_another_length(self):
        self.assertIn("bytes, the feed says", self.refused([self.release("0.0.12", 12, length=3)]))

    def test_refuses_a_newer_minimum_macos(self):
        self.assertIn("needs macOS 26.0", self.refused([self.release("0.0.12", 12, min_os="26.0")]))

    def test_refuses_another_download_address(self):
        for url in ("https://example.com/Dew.zip", bump.ZIP_URL.format(short="0.0.12", build=12, suffix="-x86_64")):
            with self.subTest(url=url):
                self.assertIn("update the cask's url", self.refused([self.release("0.0.12", 12, url=url)]))

    def test_an_arm64_zip_moves_the_cask_and_its_url_and_a_plain_one_moves_it_back(self):
        for short, build, suffix in (("0.0.12", 12, "-arm64"), ("0.0.13", 13, ""), ("0.0.14", 14, "-arm64")):
            with self.subTest(suffix=suffix):
                self.serve_feed([self.release(short, build, suffix=suffix)])
                self.run_bump()
                text = self.read_cask()
                self.assertEqual(self.cask_version(), f"{short},{build}")
                url = bump.URL_LINE.search(text)
                self.assertEqual(url.group(2) or "", suffix)
                # The address Homebrew builds from the url line and the version is the feed's zip.
                built = (url.group(1) + (url.group(2) or "") + ".zip").split('url "', 1)[1]
                built = built.replace("#{version.csv.first}", short).replace("#{version.csv.second}", str(build))
                self.assertEqual(built, bump.ZIP_URL.format(short=short, build=build, suffix=suffix))
                self.assertIn(bump.hashlib.sha256(f"zip {short} {build}".encode()).hexdigest(), text)

    def test_the_real_casks_url_lines_are_the_ones_it_writes(self):
        for token, text in CASKS.items():
            with self.subTest(cask=token):
                self.assertIsNotNone(bump.URL_LINE.search(text))


    # Intel's section: added once Intel's feed lists a release, then moved from that feed alone; Apple silicon's lines
    # move exactly as before, and an Intel problem never holds them.

    def sections(self, text=None):
        text = text or self.read_cask()
        spans = bump.sections(text, self.cask)
        return {chip: (text[a:b] if (a, b) != (0, len(text)) else None) for chip, (a, b) in
                ((c, span) for c, span in spans.items() if span)}

    def test_no_intel_release_yet_leaves_the_cask_apple_silicon_only(self):
        for intel in ("missing", "empty"):
            with self.subTest(intel=intel):
                self.setUp()
                if intel == "empty":
                    self.serve_feed([], feed=INTEL_STABLE)
                self.serve_feed([self.release("0.0.12", 12)])
                self.run_bump()
                text = self.read_cask()
                self.assertNotIn("on_intel", text)
                self.assertIn("depends_on arch: :arm64", text)
                self.assertEqual(self.cask_version(), "0.0.12,12")

    def test_intel_s_section_is_added_lagging_a_version_and_apple_silicon_s_lines_stay_as_they_would_be(self):
        # Apple silicon's lines with no Intel feed, for comparison.
        self.serve_feed([self.release("0.0.12", 12, suffix="-arm64")])
        self.run_bump()
        alone = self.read_cask()
        self.set_cask("0.0.10", 10)
        self.revision[STABLE] = 5
        # Intel's feed one version behind (Intel skipped 12).
        self.serve_feed([self.release("0.0.11", 11, suffix="-x86_64")], feed=INTEL_STABLE)
        self.serve_feed([self.release("0.0.12", 12, suffix="-arm64")])
        self.run_bump()
        text = self.read_cask()
        self.assertNotIn("depends_on arch:", text)
        arm, intel = self.sections(text)["arm"], self.sections(text)["intel"]
        self.assertEqual(bump.read_section(arm, self.cask, bump.ZIP_SUFFIXES)[:2], ("0.0.12", 12))
        self.assertEqual(bump.read_section(intel, self.cask, bump.INTEL_SUFFIXES)[:2], ("0.0.11", 11))
        self.assertIn("-x86_64.zip", intel)
        self.assertIn(INTEL_STABLE, intel)
        self.assertIn(bump.hashlib.sha256(b"zip 0.0.11 11").hexdigest(), intel)
        # Apple silicon's lines are the ones it would have had alone, moved into on_arm, and nothing else changed.
        head, livecheck = bump.ARM_HEAD.search(alone), bump.ARM_LIVECHECK.search(alone)
        self.assertEqual(arm, bump.indent(head.group(0)) + "\n" + bump.indent(livecheck.group(0)[1:]))
        rest = alone.replace(head.group(0), "").replace(livecheck.group(0), "").replace(bump.ARM_ONLY, "")
        self.assertEqual(bump.BLOCK.sub("", text).replace("\n\n", "\n"), rest.replace("\n\n", "\n"))
        # Then each moves from its own feed alone.
        self.serve_feed([self.release("0.0.13", 13, suffix="-arm64")])
        self.run_bump()
        sections = self.sections()
        self.assertEqual(bump.read_section(sections["arm"], self.cask, bump.ZIP_SUFFIXES)[:2], ("0.0.13", 13))
        self.assertEqual(bump.read_section(sections["intel"], self.cask, bump.INTEL_SUFFIXES)[:2], ("0.0.11", 11))
        self.serve_feed([self.release("0.0.13", 13, suffix="-x86_64")], feed=INTEL_STABLE)
        self.run_bump()
        self.assertEqual(bump.read_section(self.sections()["intel"], self.cask, bump.INTEL_SUFFIXES)[:2], ("0.0.13", 13))

    def test_an_intel_problem_never_holds_apple_silicon_s_move(self):
        for problem in ("signature", "address", "channel"):
            with self.subTest(problem=problem):
                self.setUp()
                url = bump.ZIP_URL.format(short="0.0.11", build=11, suffix="-arm64") if problem == "address" else None
                self.serve_feed([self.release("0.0.11", 11, suffix="-x86_64", url=url,
                                              sign_zip=problem != "signature")],
                                feed=INTEL_STABLE, channel="stable" if problem == "channel" else None)
                self.serve_feed([self.release("0.0.12", 12)])
                with self.assertRaises(bump.Refused):   # the job fails, so someone hears
                    self.run_bump()
                text = self.read_cask()
                self.assertEqual(self.cask_version(), "0.0.12,12")   # Apple silicon's still moved
                self.assertNotIn("on_intel", text)
                self.assertIn("depends_on arch: :arm64", text)

    def test_the_real_casks_take_an_intel_section(self):
        for token, text in [*FIXTURES.items(), *((f"{t} (Casks/)", c) for t, c in CASKS.items())]:
            spans = bump.sections(text, token)
            if spans["intel"] is not None:
                continue   # already has it: test_the_real_casks_read_in_either_layout
            with self.subTest(cask=token):
                feed = bump.read_section(text, token, bump.ZIP_SUFFIXES)[2]
                added = bump.with_intel_section(text, token, bump.intel_feed(feed))
                spans = bump.sections(added, token)
                self.assertEqual(bump.read_section(added[slice(*spans["intel"])], token, bump.INTEL_SUFFIXES)[2],
                                 bump.intel_feed(feed))
                self.assertEqual(bump.read_section(added[slice(*spans["arm"])], token, bump.ZIP_SUFFIXES)[:3],
                                 bump.read_section(text, token, bump.ZIP_SUFFIXES)[:3])

    def test_the_real_casks_read_in_either_layout(self):
        for token, text in CASKS.items():
            with self.subTest(cask=token):
                spans = bump.sections(text, token)
                feed = bump.read_section(text[slice(*spans["arm"])], token, bump.ZIP_SUFFIXES)[2]
                if spans["intel"] is None:
                    self.assertIn(bump.ARM_ONLY, text)
                else:
                    self.assertEqual(bump.read_section(text[slice(*spans["intel"])], token, bump.INTEL_SUFFIXES)[2],
                                     bump.intel_feed(feed))
                    self.assertNotIn("depends_on arch:", text)


if __name__ == "__main__":
    unittest.main()
