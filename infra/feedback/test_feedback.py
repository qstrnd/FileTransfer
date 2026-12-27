"""python3 infra/feedback/test_feedback.py: runs the template's own code without AWS."""
import base64, io, json, os, re, sys, textwrap, types, unittest

template = open(os.path.join(os.path.dirname(os.path.abspath(__file__)), "template.yaml")).read()
code = textwrap.dedent(re.search(r"ZipFile: \|\n(.*?)\n  Api:", template, re.S).group(1))
JPEG = b"\xff\xd8\xff" + b"x" * 100


class Refused(Exception):
    def __init__(self, item=None):
        self.response = {"Item": item}


class AWS:
    """The three services, as far as the function uses them."""

    def __init__(self):
        self.mails, self.files, self.rows, self.broken = [], {}, {}, False
        self.exceptions = types.SimpleNamespace(ConditionalCheckFailedException=Refused, ClientError=KeyError)

    def publish(self, **mail):
        if self.broken:
            raise RuntimeError
        self.mails.append(mail)

    def put_object(self, Bucket, Key, Body, ContentType):
        self.files[Key] = Body

    def get_object(self, Bucket, Key):
        return {"Body": io.BytesIO(self.files[Key])}

    def update_item(self, Key, ExpressionAttributeValues, **_):
        values = {k: int(v["N"]) for k, v in ExpressionAttributeValues.items()}
        key = Key["id"]["S"]
        if key in self.rows and self.rows[key] > values[":room"]:
            raise Refused
        self.rows[key] = self.rows.get(key, 0) + values[":a"]

    def put_item(self, Item, ExpressionAttributeValues, **_):
        old = self.rows.get(Item["id"]["S"])
        if old and int(old["expires"]["N"]) > int(ExpressionAttributeValues[":now"]["N"]):
            raise Refused(old)
        self.rows[Item["id"]["S"]] = Item

    def delete_item(self, Key, **_):
        self.rows.pop(Key["id"]["S"])


class Feedback(unittest.TestCase):
    def setUp(self):
        self.aws = AWS()
        sys.modules["boto3"] = types.SimpleNamespace(client=lambda name: self.aws)
        os.environ.update(TOPIC="topic", BUCKET="bucket", TABLE="table")
        self.module, self.now, self.people = {}, 1_800_000_000, 0
        exec(code, self.module)
        self.module["time"] = types.SimpleNamespace(time=lambda: self.now)

    def post(self, body=None, sender=None, ip="1.2.3.4", encoded=False, **fields):
        self.people += 1
        if body is None:
            body = {"message": "Hi", "sender": sender or f"somebody-with-an-id-{self.people}", **fields}
        raw = body if isinstance(body, str) else json.dumps(body)
        if encoded:
            raw = base64.b64encode(raw.encode()).decode()
        reply = self.module["handler"]({"body": raw, "isBase64Encoded": encoded, "requestContext": {
            "http": {"sourceIp": ip}, "domainName": "api.example"}}, None)
        return reply["statusCode"], json.loads(reply["body"])

    def test_sends_what_was_written(self):
        self.assertEqual(self.post(message=" Grüße 👋 ", appVersion="1.0 (34)", system="iPhone, iOS 26.1")[0], 200)
        self.assertEqual(self.aws.mails[0]["Message"], "Grüße 👋\n\n--\nFileTransfer 1.0 (34)\niPhone, iOS 26.1")

    def test_reads_an_encoded_body(self):
        self.assertEqual(self.post(encoded=True)[0], 200)

    def test_links_to_the_screenshots(self):
        self.assertEqual(self.post(screenshots=[base64.b64encode(JPEG).decode()] * 5)[0], 200)
        links = re.findall(r"https://api.example/screenshots/(\S+)", self.aws.mails[0]["Message"])
        self.assertEqual(len(set(links)), 5)
        shown = self.module["handler"]({"pathParameters": {"key": links[0]}}, None)
        self.assertEqual(base64.b64decode(shown["body"]), JPEG)
        for key in ("", "../secret", "a" * 43 + ".jpg"):
            self.assertEqual(self.module["handler"]({"pathParameters": {"key": key}}, None)["statusCode"], 404)

    def test_refuses_what_is_no_feedback(self):
        shot = base64.b64encode(JPEG).decode()
        big = base64.b64encode(JPEG + b"x" * 1_500_000).decode()
        for body in ("", "no json", "[]", "5", {}):
            self.assertEqual(self.post(body)[0], 400, body)
        for fields in ({"message": " "}, {"message": 5}, {"sender": "short"}, {"screenshots": [shot] * 6},
                       {"screenshots": [big] * 3}, {"screenshots": ["%%"]}, {"screenshots": [5]},
                       {"screenshots": [base64.b64encode(b"<html>").decode()]}, {"screenshots": "x"}):
            self.assertEqual(self.post(**fields)[0], 400, fields.keys())
        self.assertEqual((self.aws.mails, self.aws.files, self.aws.rows), ([], {}, {}))

    def test_one_a_day_from_each_sender(self):
        sender = "the-same-app-every-time"
        self.assertEqual(self.post(sender=sender)[0], 200)
        self.now += 3600
        self.assertEqual(self.post(sender=sender), (429, {"reason": "recent", "wait": 82800}))
        self.assertEqual(self.post()[0], 200)
        self.now += 82800
        self.assertEqual(self.post(sender=sender)[0], 200)

    def test_limits_an_address(self):
        answers = [self.post(ip=f"2001:db8:1:2::{n}")[0] for n in range(12)]
        self.assertEqual((answers.count(200), answers.count(429)), (10, 2))
        self.assertEqual(self.post()[0], 200)

    def test_limits_the_day(self):
        answers = [self.post(ip=f"10.0.0.{n}")[0] for n in range(210)]
        self.assertEqual((answers.count(200), answers.count(429)), (200, 10))
        self.now += 86400
        self.assertEqual(self.post()[0], 200)

    def test_limits_the_size_of_a_day(self):
        self.module["BYTES_PER_DAY"] = 250
        shots = [base64.b64encode(JPEG).decode()]
        sender = "someone-who-comes-too-late"
        self.assertEqual([self.post(screenshots=shots)[0] for _ in range(2)], [200, 200])
        self.assertEqual(self.post(sender=sender, screenshots=shots), (429, {"reason": "busy"}))
        self.assertEqual(len(self.aws.files), 2)
        # Refused for no fault of theirs: they may try again at once.
        self.assertEqual(self.post(sender=sender)[0], 200)

    def test_a_failed_email_does_not_count(self):
        self.aws.broken = True
        with self.assertRaises(RuntimeError):
            self.post(sender="somebody-with-bad-luck")
        self.aws.broken = False
        self.assertEqual(self.post(sender="somebody-with-bad-luck")[0], 200)

    def test_keeps_neither_id_nor_address(self):
        self.post(sender="somebody-with-a-secret", ip="1.2.3.4")
        self.assertNotRegex(str(self.aws.rows), "secret|1\\.2\\.3")


if __name__ == "__main__":
    unittest.main()
