"""compose.py <frame tool> <raw folder> <language>...: puts captions.json on the raw screenshots."""
import json, os, subprocess, sys
from concurrent.futures import ThreadPoolExecutor

here = os.path.dirname(os.path.abspath(__file__))
out = os.path.join(here, "../../fastlane/store")
captions = json.load(open(os.path.join(here, "captions.json")))
# width height, screenshot width, its top, corner radius, bezel, font size
PHONE = "1320 2868 1070 420 150 22 112".split()
PAD = "2064 2752 1640 400 50 34 120".split()
MAC = "2880 1800 1960 270 30 0 100".split()
MOBILE = ["connected", "receivedPhotos", "sending", "browserAccess", "folder", "sharedItems"]
DESKTOP = ["connected", "sending", "folder", "sharedItems"]

frame, raw, languages = sys.argv[1], sys.argv[2], sys.argv[3:]
jobs = []
for language in languages:
    for kind, store, size, scenarios in (("phone", "ios", PHONE, MOBILE), ("pad", "ios", PAD, MOBILE), ("mac", "osx", MAC, DESKTOP)):
        folder = f"{out}/{store}/{language}"
        os.makedirs(folder, exist_ok=True)
        for number, scenario in enumerate(scenarios, 1):
            jobs.append([frame, f"{raw}/{kind}-{scenario}.{language}.png", f"{folder}/{kind}-{number}-{scenario}.png",
                         *size, language, captions[language][scenario]])
with ThreadPoolExecutor(4) as pool:
    results = list(pool.map(lambda job: subprocess.run(job, capture_output=True).returncode, jobs))
failed = [job[2] for job, code in zip(jobs, results) if code]
print(f"{len(jobs) - len(failed)} of {len(jobs)} pictures made in fastlane/store")
sys.exit("Failed:\n" + "\n".join(failed) if failed else 0)
