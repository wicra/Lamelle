"""What the thread that made the app stop was doing, from a report of the system (.ips)."""
import json, sys

_, body = open(sys.argv[1]).read().split("\n", 1)
report = json.loads(body)
print(report.get("exception"), report.get("termination", {}).get("indicator"), report.get("asi"))
images = report["usedImages"]
thread = next((t for t in report["threads"] if t.get("triggered")), report["threads"][0])
print(thread.get("name"), thread.get("queue"))
for frame in thread["frames"][:50]:
    print(f"  {images[frame['imageIndex']].get('name')}  {frame.get('symbol', hex(frame['imageOffset']))[:200]}")
