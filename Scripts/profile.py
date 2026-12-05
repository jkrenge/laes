"""Summarises an xctrace Time Profiler export (Scripts/bench.sh writes one): how long the main thread was busy, the
frames it spent that time in (self), and the app's own frames (inclusive).
  python3 Scripts/profile.py <export.xml> [regex for the app frames]
  FROM=<seconds> skips the samples before that point in the trace."""
import os, sys, re, collections
import xml.etree.ElementTree as ET

path = sys.argv[1]
tree = ET.parse(path)
root = tree.getroot()

# xctrace exports reuse nodes by id: <tag id="N" ...> first time, <tag ref="N"/> later.
ids = {}
for el in root.iter():
    if 'id' in el.attrib:
        ids[el.attrib['id']] = el

def deref(el):
    return ids.get(el.attrib['ref'], el) if 'ref' in el.attrib else el

rows = []
for row in root.iter('row'):
    thread = row.find('thread')
    bt = row.find('tagged-backtrace')
    bt = bt if bt is not None else row.find('backtrace')
    if thread is None or bt is None:
        continue
    thread = deref(thread)
    bt = deref(bt)
    frames = [deref(f).attrib.get('name', '?') for f in bt.findall('frame')]
    rows.append((thread.attrib.get('id') or thread.attrib.get('ref'), row, frames))
# The main thread is the one running NSApplicationMain.
main_ids = {t for t, _, frames in rows if any(f in ('NSApplicationMain', 'main') or 'NSApplicationMain' in f for f in frames)}
ax_total = [0]
main_total = 0
self_counts = collections.Counter()
incl = collections.Counter()
t0 = float(os.environ.get('FROM', '0'))   # seconds into the trace; earlier samples (launch, first sync) are skipped
times = []
for t, row, frames in rows:
    if t not in main_ids:
        continue
    st = row.find('sample-time')
    st = deref(st) if st is not None else None
    secs = int(st.text) / 1e9 if st is not None else 0
    if secs < t0:
        continue
    times.append(secs)
    if any('NSAccessibility' in f or 'AXRuntime' in f or '_AXSPerformAction' in f for f in frames):
        ax_total[0] += 1   # answering the test driver's accessibility queries, not the app's own work
        continue
    weight = row.find('weight')
    w = 1
    if weight is not None:
        weight = deref(weight)
        try:
            w = int(weight.text) / 1_000_000  # ns -> ms
        except Exception:
            w = 1
    main_total += w
    if frames:
        self_counts[frames[0]] += w
    seen = set()
    for name in frames:
        if name in seen:
            continue
        seen.add(name)
        incl[name] += w

print(f"main thread busy: {main_total:.0f} ms (excluding {ax_total[0]} accessibility samples)")
print("\n-- top self --")
for name, c in self_counts.most_common(25):
    print(f"{c:8.1f}  {name[:150]}")
pat = re.compile(sys.argv[2]) if len(sys.argv) > 2 else re.compile(r'Laes|laes|WeekRow|DayGrid|TodoSlot|EventBlock|AppStore|Calendar|tasksDue|allDayBars|layoutEvents|hasCategory|visible')
if times: print(f"window: {min(times):.1f}s to {max(times):.1f}s")
print("\n-- inclusive, top --")
for name, c in incl.most_common(60):
    print(f"{c:8.1f}  {name[:140]}")
print("\n-- inclusive, app-related --")
for name, c in incl.most_common():
    if pat.search(name):
        print(f"{c:8.1f}  {name[:150]}")
