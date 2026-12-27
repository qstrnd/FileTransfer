"""python3 -m unittest infra/feedback/test_feedback.py: runs the template's own code without AWS."""
import base64, json, os, re, sys, textwrap, types, unittest

template = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "template.yaml")).read()
code = textwrap.dedent(re.search(r"ZipFile: \|\n(.*?)\n  Api:", template, re.S).group(1))


class Feedback(unittest.TestCase):
    def setUp(self):
        self.mails = []
        client = types.SimpleNamespace(publish=lambda **mail: self.mails.append(mail))
        sys.modules["boto3"] = types.SimpleNamespace(client=lambda name: client)
        os.environ["TOPIC"] = "topic"
        self.module = {}
        exec(code, self.module)

    def post(self, body, **event):
        raw = body if isinstance(body, str) else json.dumps(body)
        return self.module["handler"]({"body": raw, **event}, None)["statusCode"]

    def test_sends_what_was_written(self):
        self.assertEqual(self.post({"message": " Grüße 👋 ", "appVersion": "1.0 (33)", "system": "iPhone, iOS 26.1"}), 204)
        self.assertEqual(self.mails[0]["Message"], "Grüße 👋\n\n--\nFileTransfer 1.0 (33)\niPhone, iOS 26.1")

    def test_reads_an_encoded_body(self):
        self.assertEqual(self.post(base64.b64encode(b'{"message":"Hi"}').decode(), isBase64Encoded=True), 204)

    def test_refuses_what_is_no_feedback(self):
        for body in ("", "no json", "[]", {}, {"message": "  "}, {"message": 5}):
            self.assertEqual(self.post(body), 400, body)
        self.assertEqual(self.mails, [])

    def test_cuts_a_huge_message(self):
        self.post({"message": "x" * 1_000_000})
        self.assertLess(len(self.mails[0]["Message"]), 10_100)

    def test_stops_a_flood_and_goes_on_an_hour_later(self):
        answers = [self.post({"message": "Hi"}) for _ in range(40)]
        self.assertEqual((answers.count(204), answers.count(429)), (30, 10))
        self.module["sent"][:] = [t - 3601 for t in self.module["sent"]]
        self.assertEqual(self.post({"message": "Hi"}), 204)


if __name__ == "__main__":
    unittest.main()
