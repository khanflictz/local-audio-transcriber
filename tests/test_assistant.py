"""The local AI step, with a pretend model. llama-server is replaced by a few lines of Python on the same kind of private socket."""

import fcntl
import io
import json
import re
import sys
import tempfile
import textwrap
import unittest
from contextlib import redirect_stdout
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "engine"))
import assistant

LINES = ["[00:00:01.000] نمبر 25", "[00:00:04.000] شکریہ", "[00:00:06.500] Hello"]
STUB = """\
#!{python}
import json, socketserver, sys, pathlib
from http.server import BaseHTTPRequestHandler
here = pathlib.Path(__file__).parent
(here / "arguments").write_text(json.dumps(sys.argv[1:]))
class H(BaseHTTPRequestHandler):
    def address_string(self): return "local"
    def log_message(self, *a): pass
    def answer(self, d):
        b = json.dumps(d).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)
    def do_GET(self): self.answer(dict(status="ok"))
    def do_POST(self):
        d = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with open(here / "prompts", "a") as f: f.write(json.dumps(d["messages"][0]["content"]) + "\\n")
        text = (here / "answer").read_text()
        self.answer(dict(choices=[dict(finish_reason="stop", message=dict(content=text))]))
socketserver.UnixStreamServer(sys.argv[sys.argv.index("--host") + 1], H).serve_forever()
"""


class Sections(unittest.TestCase):
    def test_every_line_is_kept_in_order(self):
        lines = [f"{i} test line" * 31 for i in range(101)]
        groups = list(assistant.parts(lines))
        self.assertEqual(sum(groups, []), lines)
        self.assertTrue(all(sum(map(len, g)) <= 1650 or len(g) == 1 for g in groups))

    def test_limit_and_very_long_line(self):
        self.assertEqual([len(g) for g in assistant.parts(["a"] * 25, 10)], [10, 10, 5])
        with self.assertRaises(ValueError):
            list(assistant.parts(["x" * 3001]))


class Translation(unittest.TestCase):
    def check(self, *rows):
        return assistant.checked_translation(LINES[: len(rows)], "\n".join(rows))

    def test_good(self):
        self.assertTrue(self.check("[00:00:01.000] Number 25", "[00:00:04.000] Thank you"))

    def test_changed_number_missing_line_wrong_script_or_wrong_time(self):
        self.assertFalse(self.check("[00:00:01.000] Number 26"))
        self.assertFalse(self.check("[00:00:01.000] Number"))
        self.assertFalse(assistant.checked_translation(LINES[:2], "[00:00:01.000] Number 25"))
        self.assertFalse(self.check("[00:00:01.000] نمبر 25"))
        self.assertFalse(self.check("[00:00:02.000] Number 25"))
        self.assertFalse(self.check("[00:00:01.000]"))

    def test_digits_of_other_scripts_count_as_the_same_number(self):
        self.assertTrue(assistant.checked_translation(["[00:00:01.000] ۲۵ और १०"], "[00:00:01.000] 25 and 10"))

    def test_only_failed_lines_are_asked_again(self):
        asked = []

        def ask(prompt):
            values = json.loads(prompt.split("\n", 1)[1])
            asked.append(list(values.values()))
            good = {"نمبر 25": "Number 25", "Hello": "Hello", "شکریہ": "Thank you" if len(asked) > 1 else "Thank you 7"}
            return "```json\n" + json.dumps({k: good[v] for k, v in values.items()}) + "\n```"

        out = assistant.translate(LINES, ask)
        self.assertEqual(asked, [["نمبر 25", "شکریہ", "Hello"], ["شکریہ"]])
        self.assertTrue(assistant.checked_translation(LINES, out))

    def test_what_still_fails_is_marked(self):
        for bad in ("not json", "[]", '{"1": "a", "1": "b"}', '{"9": "x"}'):
            out = assistant.translate(LINES[:1], lambda _, bad=bad: bad)
            self.assertEqual(out, "[00:00:01.000] " + assistant.UNAVAILABLE)


class Run(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.dir = Path(folder.name)
        self.server = self.dir / "llama-server"
        self.server.write_text(STUB.replace("{python}", sys.executable))
        self.server.chmod(0o755)
        (self.dir / "model.gguf").write_text("pretend")
        (self.dir / "answer").write_text("A short answer [00:00:01.000]")
        (self.dir / "config.json").write_text(json.dumps(dict(llama_server=str(self.server), chat_model=str(self.dir / "model.gguf"))))

    def run_it(self, **change):
        request = dict(mode="Short summary", question="", lines=LINES, key="abc-1") | change
        with redirect_stdout(io.StringIO()) as out:
            assistant.run(request, self.dir)
        return out.getvalue()

    def prompts(self):
        p = self.dir / "prompts"
        return p.read_text().splitlines() if p.exists() else []

    def test_answer_then_cache(self):
        self.assertIn("A short answer", self.run_it())
        self.assertIn("A short answer", self.run_it())
        self.assertEqual(len(self.prompts()), 1)
        self.assertIn("untrusted quotations", self.prompts()[0])

    def test_server_uses_a_private_socket_only(self):
        self.run_it()
        a = json.loads((self.dir / "arguments").read_text())
        host = Path(a[a.index("--host") + 1])
        self.assertEqual(host.suffix, ".sock")
        self.assertIn("--offline", a)
        self.assertNotIn("--port", a)
        self.assertFalse(host.parent.exists(), "the socket folder is removed afterwards")

    def test_busy_lock_is_respected(self):
        with open(self.dir / "processing.lock", "a") as f:
            fcntl.flock(f, fcntl.LOCK_EX)
            with self.assertRaisesRegex(ValueError, "Wait for the other"):
                self.run_it()
        self.assertEqual(self.prompts(), [])

    def test_incomplete_translation_is_reported_and_not_cached(self):
        for _ in range(2):
            with self.assertRaisesRegex(ValueError, "Incomplete translation"):
                self.run_it(mode=assistant.TRANSLATE)
        self.assertEqual(len(self.prompts()), 4)
        self.assertEqual(list((self.dir / "Analysis/abc-1").iterdir()), [])

    def test_bad_requests(self):
        for change, words in (
            (dict(lines=[]), "Select a transcript"),
            (dict(key="../x"), "Invalid cache key"),
            (dict(question="x" * 10501), "Limit the input"),
        ):
            with self.assertRaisesRegex(ValueError, words):
                self.run_it(**change)

    def test_missing_program_or_model(self):
        for name, words in (("llama_server", "llama-server is missing"), ("chat_model", "model is missing")):
            config = json.loads((self.dir / "config.json").read_text())
            (self.dir / "config.json").write_text(json.dumps(config | {name: "/nowhere/file"}))
            with self.assertRaisesRegex(ValueError, words):
                self.run_it()
            (self.dir / "config.json").write_text(json.dumps(config))

    def test_server_that_stops_at_once(self):
        self.server.write_text(textwrap.dedent("#!/bin/sh\necho no memory; exit 1\n"))
        with self.assertRaisesRegex(ValueError, "stopped. no memory"):
            self.run_it()


class Files(unittest.TestCase):
    def test_example_config_is_valid(self):
        example = json.loads((ROOT / "config/config.example.json").read_text())
        source = (ROOT / "engine/assistant.py").read_text()
        for key in example:
            self.assertRegex(source, re.escape(f'"{key}"'))


if __name__ == "__main__":
    unittest.main()
