"""Checks .STG files that Arranger Bench wrote, without any of the app's code.

    BENCH_STG=/new/folder BENCH_STG_COUNT=3000 ./scripts/test.sh --filter KorgStageFuzzTests
    python3 -I scripts/check-stg.py /new/folder

For each edit the folder holds the file before (.old), the file after (.new) and what was asked for (.json). This reads both files
from the first byte to the last and checks lengths, nesting and lists, the music of every pattern, what every chord plays, and that
nothing else changed.
"""
import collections, html, json, os, re, struct, sys
import xml.etree.ElementTree as ET

CHORDS = "Maj Maj6 Maj7 Maj7b5 Sus4 Sus2 Maj7sus4 Min Min6 Min7 Min7b5 Minmaj7 Dom7 Dom7b5 Dom7sus4 Dim Dimmaj7 Aug Aug7 Augmaj7 MajNo3 MajNo3No5 Majb5 Dim7".split()
# The same as the app writes them.
SYMBOLS = "Maj Maj6 Maj7 Maj7b5 sus4 sus2 Maj7sus4 m m6 m7 m7b5 mM7 7 7b5 7sus4 dim dimM7 aug 7aug Maj7aug 1+5 1+8 b5 dim7".split()
TRACKS = ["Bass", "Drum", "Perc", "Acc1", "Acc2", "Acc3", "Acc4", "Acc5"]
SCENES = {"Intro1": (1, 4), "Intro2": (2, 5), "CountIn": (3, 11), "Var1": (4, 0), "Var2": (5, 1), "Var3": (6, 2), "Var4": (7, 3), "Fill1": (8, 6), "Fill2": (9, 7),
          "Fill3": (10, 13), "Fill4": (11, 14), "Break": (12, 10), "End1": (13, 8), "End2": (14, 9), "End3": (15, 12)}
ROOTS = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


class Bad(Exception):
    pass


def need(ok, *what):
    if not ok:
        raise Bad(" ".join(map(str, what)))


# ---- the container

def tree(b):
    """The nodes as lists [name, leaf bytes or None, children]. Every length has to fit exactly."""
    need(b[:7] == b"Root\0\1\0", "head")
    need(struct.unpack(">I", b[7:11])[0] == len(b) - 11, "length of the file")

    def nodes(p, end):
        out = []
        while p < end:
            a = b.index(b"\0", p, end)
            z = b.index(b"\0", a + 1, end)
            size, = struct.unpack(">I", b[z + 1:z + 5])
            kind, name, p = b[p:a], b[a + 1:z], z + 5
            need(p + size <= end, "a node is longer than its parent", name)
            need(kind in (b"Leaf", b"Branch"), "kind of node", kind)
            out.append([name.decode("latin-1"), b[p:p + size], []] if kind == b"Leaf" else [name.decode("latin-1"), None, nodes(p, p + size)])
            p += size
        need(p == end, "nesting")
        return out
    return nodes(11, len(b))


def child(node, name):
    hit = [c for c in node[2] if c[0] == name]
    need(len(hit) == 1, "one", name, "in", node[0])
    return hit[0]


# ---- MIDI

def midi(b):
    """The head, and for each track its bytes, its events (tick, status, data) and its end."""
    need(b[:8] == b"MThd\0\0\0\6", "MIDI head")
    kind, count, ppq = struct.unpack(">HHH", b[8:14])
    need(kind == 1 or kind == 0 and count == 1, "kind of MIDI file")
    out, p = [], 14
    for _ in range(count):
        need(b[p:p + 4] == b"MTrk", "MTrk")
        size, = struct.unpack(">I", b[p + 4:p + 8])
        t = b[p + 8:p + 8 + size]
        need(len(t) == size, "length of a track")
        p += 8 + size
        out.append((t,) + events(t))
    need(p == len(b), "bytes after the last track")
    return kind, ppq, out


def events(t):
    p, tick, status, out = 0, 0, 0, []

    def number():
        nonlocal p
        v = 0
        for _ in range(4):
            v = v << 7 | t[p] & 127
            p += 1
            if t[p - 1] < 128:
                return v
        raise Bad("a number in MIDI")
    while True:
        tick += number()
        if t[p] == 0xFF:
            kind = t[p + 1]
            p += 2
            n = number()
            data = t[p:p + n]
            p += n
            status = 0
            if kind == 0x2F:
                need(p == len(t) and n == 0, "end mark in its place")
                return out, tick
            out.append((tick, 0xFF00 | kind, data))
        elif t[p] in (0xF0, 0xF7):
            s = t[p]
            p += 1
            n = number()
            out.append((tick, s, t[p:p + n]))
            p += n
            status = 0
        else:
            if t[p] >= 128:
                status = t[p]
                p += 1
            need(status >= 128, "running status")
            n = 1 if status >> 4 in (12, 13) else 2
            need(all(x < 128 for x in t[p:p + n]) and p + n <= len(t), "data bytes")
            out.append((tick, status, t[p:p + n]))
            p += n


def music(track, start):
    """Notes [start, length, key, velocity] and controllers [tick, status, value, value]. The first note of a key ends first."""
    notes, control, sounding = [], [], collections.defaultdict(list)
    _, ev, end = track
    for tick, s, d in ev:
        if s > 255 or s >= 0xF0:
            continue
        need(tick >= start, "music in the set-up bar")
        k = s & 0xF0
        if k == 0x90 and d[1]:
            notes.append([tick - start, end - tick, d[0], d[1]])
            sounding[d[0]].append(notes[-1])
        elif k in (0x80, 0x90):
            if sounding[d[0]]:
                n = sounding[d[0]].pop(0)
                n[1] = tick - start - n[0]
        else:
            control.append([tick - start, k, d[0], d[1] if len(d) > 1 else 0])
    return plain(notes), control


def plain(notes):
    """In one order. Of notes on one key that overlap, the file can't say which one an end belongs to."""
    out, keys = [], collections.defaultdict(list)
    for n in notes:
        keys[n[2]].append(n)
    for k in sorted(keys):
        on = sorted((n[0], n[3]) for n in keys[k])
        off = sorted(n[0] + max(1, n[1]) for n in keys[k])
        out += [[a, z, k, v] for (a, v), z in zip(on, off)]
    return out


# ---- a style

class Clip:
    def __init__(self, node):
        self.node, self.name = node, node[0]
        self.kind, self.ppq, self.tracks = midi(child(node, "Main.mid")[1])
        self.xml = child(node, "ClipDescription.xml")[1]
        about = ET.fromstring(self.xml)
        self.start = self.tracks[0][2]
        self.music = [music(t, self.start) for t in self.tracks[1:]]
        self.length = [t[2] - self.start for t in self.tracks[1:]]
        need(all(x >= 0 for x in self.length), "a pattern that ends before it begins")
        table = [about.findall(".//CHORD_TABLE/" + c) for c in CHORDS]
        self.table = [int(x[0].get("cv")) for x in table] if all(len(x) == 1 for x in table) else [1] * 24
        self.hasTable = all(len(x) == 1 for x in table)
        need(self.hasTable or not about.findall(".//*[@cv]"), "a Chord Table that is not whole")
        need(not any((e.text or "").strip() or (e.tail or "").strip() for e in about.iter()), "text between the elements")
        self.source = {}
        for e in about.findall(".//ORIGINAL_CHORD/*"):
            need(re.fullmatch("CV[1-6]", e.tag), "an original chord named", e.tag)
            r = e.get("root")
            self.source[int(e.tag[2:])] = [str(int(r) if r.isdigit() else ROOTS[r]), e.get("chord")]
        first = {}
        for _, s, d in self.tracks[0][1]:
            need(s > 255 or s & 0xF0 not in (0x80, 0x90), "a note in the set-up bar")
            if s <= 255 and s & 0xF0 == 0xB0:
                first.setdefault(d[0], d[1])
            if s <= 255 and s & 0xF0 == 0xC0:
                first.setdefault("sound", d[0])
        self.sound = [first.get(x) for x in (0, 32, "sound", 7, 11)]

    def plays(self, cv):
        return self.music[cv - 1] if 0 < cv <= len(self.music) and self.music[cv - 1][0] else ([], [])


class Style:
    def __init__(self, b):
        self.root = tree(b)
        self.scene = child(child(["", None, self.root], "Main.ssn"), "SongStyle1.scn")
        cores = [c for c in self.scene[2] if c[0].endswith(".stc")]
        need(len(cores) == 1, "one style")
        self.core, self.name = cores[0], cores[0][0][:-4]
        self.session = child(self.core, "Main.ssn")
        self.sections, self.meter = {}, {}
        listed = []
        for r in ET.fromstring(child(self.session, "SessionDescription.xml")[1]).findall("RESOURCE"):
            n = r.get("name")[:-4]
            need(SCENES[n] == (int(r.get("scenenum")), int(r.get("role"))), "number and role of", n)
            listed.append(n)
        need(listed == [c[0][:-4] for c in self.session[2] if c[1] is None], "the list of sections")
        need(listed == sorted(listed, key=lambda n: SCENES[n]), "the order of the sections")
        for n in listed:
            node = child(self.session, n + ".scn")
            about = ET.fromstring(child(node, "SceneDescription.xml")[1])
            names = [(r.get("name"), int(r.get("track"))) for r in about.findall("RESOURCE")]
            need([x for x, _ in names] == [c[0] for c in node[2] if c[1] is None], "the list of tracks in", n)
            need(all(TRACKS.index(x[:-4]) + 1 == k for x, k in names if x.endswith(".pdc")), "track numbers in", n)
            m = about.find(".//TimeSignature")
            self.meter[n] = (int(m.get("numerator")), 1 << int(m.get("denominator")))
            self.sections[n] = {TRACKS.index(c[0][:-4]): Clip(c) for c in node[2] if c[0].endswith(".pdc")}
        self.us = float(ET.fromstring(child(["", None, self.root], "StageDescription.xml")[1]).find(".//Tempo").get("value"))
        # Read as bytes, because a name need not be valid text.
        inner = re.search(r'<RESOURCE name="([^"]*)"', child(self.scene, "SceneDescription.xml")[1].decode("latin-1"))[1]
        need(html.unescape(inner) == self.core[0], "the name in the list")

    def mix(self, section, chord):
        return {t: c.plays(c.table[chord]) for t, c in self.sections[section].items() if c.plays(c.table[chord])[0]}


# ---- the comparison


def masked(b, kind):
    s = b.decode("latin-1")
    if kind == "new":
        s = re.sub(r'(<(?:Loop|Sync) )[^>]*', r"\1", s)
    if kind in ("clip", "new"):
        s = re.sub(r"<ORIGINAL_CHORD\s*/>|<ORIGINAL_CHORD>.*?</ORIGINAL_CHORD>", "<O/>", s, flags=re.S)
        s = re.sub(r'(<\w+ cv=")\d+"', r'\1"', s)
    elif kind == "tempo":
        s = re.sub(r'(<Tempo (?:bpm|value)=")[\d.]+"', r'\1"', s)
    return s


def setup(track):
    """What must stay in the set-up bar: everything but the sound, volume, expression and the value of the tempo."""
    return [(t, s, b"" if s == 0xFF51 else d) for t, s, d in track[1] if s > 255 or not (s & 0xF0 == 0xC0 or s & 0xF0 == 0xB0 and d[0] in (0, 32, 7, 11))], track[2]


def others(track, start, end):
    return collections.Counter((t, s, d) for t, s, d in track[1] if (s > 255 or s >= 0xF0) and t <= end + start)


def title(s, cv, t):
    word, number = re.fullmatch(r"([A-Za-z]+?)(\d?)", s).groups()
    word, number = {"Var": "Variation", "End": "Ending", "CountIn": "Intro"}.get(word, word), "3" if s == "CountIn" else number
    return "%s, chord variation %d, %s" % ((word + " " + number).strip(), cv, TRACKS[t].replace("Acc", "Acc "))


def named(want, start, place, chord=None):
    """Whether the note that begins like this, or holds this, names the place, and the chord if one is given."""
    for n in want["notes"]:
        if start in n and place in n:
            if chord is None or chord in n.split(place + " (")[-1].split(")")[0].split(", "):
                return True
    return False


def silent_patterns(old, new, want, count):
    """Controllers of patterns that have no notes in the old file. The app has to show them, and keep or change them as asked, or say so."""
    for s, clips in old.sections.items():
        for t, a in clips.items():
            for cv, (notes, there) in enumerate(a.music, 1):
                if notes or not there:
                    continue
                place, b = "%s %d" % (s, cv), new.sections[s][t]
                p, q = want["old"].get(place), want["new"].get(place)
                got = b.music[cv - 1]
                hidden = not p or bool(p["tracks"][t]["notes"])
                if not hidden:
                    need(ordered(p["tracks"][t]["controls"]) == there, place, TRACKS[t], "controllers without notes are not shown")
                if got[1] == there:
                    count["controllers without notes, kept"] += len(there)
                elif hidden:
                    # This is a chord variation that was empty on screen, or that showed the pattern of another one.
                    need(named(want, "in patterns without notes", title(s, cv, t)), place, TRACKS[t], "controllers without notes went without a word")
                    count["controllers without notes, replaced and said so"] += len(there)
                else:
                    need(got[1] == (ordered(q["tracks"][t]["controls"]) if q else []), place, TRACKS[t], "controllers without notes")
                    need(not q or q["tracks"][t] != p["tracks"][t] or q["bars"] != p["bars"], place, TRACKS[t], "was not edited, but lost controllers")
                    count["controllers without notes, edited"] += len(there)


def ordered(controls):
    return sorted(controls, key=lambda c: c[0])


def check(old, new, want, count):
    need(new.name == want["name"], "name", new.name)
    need(abs(60e6 / new.us - want["bpm"]) < 0.05, "tempo", new.us)
    isTempo, isName = old.us != new.us, old.name != new.name
    before, after = want["old"], want["new"]

    # What every pattern plays.
    for place, part in after.items():
        s, cv = place.split()
        cv = int(cv)
        need(s in new.sections, place, "is there")
        need(new.meter[s] == (part["beats"], part["unit"]), place, "time signature")
        clips, longest, either = new.sections[s], 0, []
        chords = [c for c, k in enumerate(want["tables"].get(s, [])) if k == cv]
        # Where the original plays other mixes on all of them, one of the patterns has to be right.
        clean = [c for c in chords if asShown(old, s, c, before.get(place))]
        chords = clean or chords
        for t, d in enumerate(part["tracks"]):
            if not d["notes"]:
                need(t not in clips or not clips[t].plays(cv)[0], place, TRACKS[t], "is silent")
                if t in clips and cv <= len(clips[t].length):
                    longest = max(longest, clips[t].length[cv - 1])
                continue
            c = clips[t]
            asked = (plain([[n[0], n[1] - n[0], n[2], n[3]] for n in d["notes"]]), d["controls"])
            mine = [cv] if c.plays(cv)[0] else sorted({c.table[x] for x in chords})
            mine = [k for k in mine if c.plays(k) == asked]
            need(mine, place, TRACKS[t], "notes and controllers")
            if TRACKS[t] not in ("Drum", "Perc") and not (all if clean else any)(c.source.get(k) == d.get("source") for k in mine):
                # Where none is chosen in the app, the file keeps its own. The app has to say so, for this very track.
                told = any("original key and chord stays on" in n and title(s, cv, t) in re.split(r"; | stays on |, where", n) for n in want["notes"])
                need(d.get("source") is None and told, place, TRACKS[t], "key and chord", [c.source.get(k) for k in mine], d.get("source"))
                count["keys kept, and said so"] += 1
            if None not in d["sound"]:
                need(c.sound == d["sound"], place, TRACKS[t], "sound", c.sound, d["sound"])
            longest = max([longest] + c.length[cv - 1:cv])
            if clean:
                longest = max([longest] + [c.length[k - 1] for k in mine])
            else:
                # Two patterns with the same notes can differ in length, and any of them may be the one that is shown.
                either.append([c.length[k - 1] for k in mine])
            count["patterns"] += 1
            count["notes"] += len(d["notes"])
            count["controllers"] += len(d["controls"])
        bar = 384 * 4 * part["beats"] // part["unit"]
        longest = max([longest] + [min(x) for x in either])
        need(part["bars"] in [-(-n // bar) for n in [longest] + sum(either, []) if n >= longest], place, "bars", longest, part["bars"])

    # What every chord plays. Where the original was shown as it plays, the new file has to play what was asked for.
    for s, table in want["tables"].items():
        for c, k in enumerate(table):
            place = "%s %d" % (s, k)
            if not asShown(old, s, c, before.get(place)):
                # Each track goes on as it was, or follows the screen if it did so before. If not, the app has to name it.
                was, now, shown, asked = old.mix(s, c), new.mix(s, c), asked_of(before.get(place)), asked_of(after.get(place))
                for t in range(8):
                    if (now.get(t) != asked.get(t)) if was.get(t) == shown.get(t) else (now.get(t) != was.get(t)):
                        need(named(want, "On some chords the original plays another pattern", title(s, 1, t).replace(", chord variation 1", ""), SYMBOLS[c]), place, TRACKS[t], CHORDS[c], "changed without a word")
                        count["mixed chords changed, and said so"] += 1
                count["mixed chords"] += 1
                continue
            need(new.mix(s, c) == asked_of(after.get(place)), place, CHORDS[c], "plays something else")
            need(fits(new, s, c, after.get(place)) or not fits(old, s, c, before.get(place)), place, CHORDS[c], "holds a pattern that is too long")
            count["chords"] += 1
    for s in set(new.sections) - set(old.sections):
        tables = {tuple(c.table) for c in new.sections[s].values() if c.hasTable}
        need(len(tables) < 2, s, "is new and its tracks disagree")
        for c in range(24):
            k = (list(tables)[0] if tables else [1] * 24)[c]
            need(new.mix(s, c) == asked_of(after.get("%s %d" % (s, k))), s, CHORDS[c], "in a new section")
            count["chords in new sections"] += 1

    silent_patterns(old, new, want, count)

    # Nothing else changed.
    def same(a, b, path):
        extra = [c for c in b[2]]
        for x in a[2]:
            name = x[0]
            if isName and name == old.core[0] and path == ["Main.ssn", "SongStyle1.scn"]:
                name = new.core[0]
            at = [i for i, y in enumerate(extra) if y[0] == name and (y[1] is None) == (x[1] is None)]
            need(at, "/".join(path + [name]), "is gone")
            y = extra[at[0]]
            for z in extra[:at[0]]:
                added(z, path)
            extra = extra[at[0] + 1:]
            if x[1] is None:
                inside = path + [x[0]]
                if x[0].endswith(".pdc") and len(path) == 5:
                    clip(path[4][:-4], TRACKS.index(x[0][:-4]))
                    need([c[0] for c in x[2]] == [c[0] for c in y[2]], "files of a pattern")
                    for p, q in zip(x[2], y[2]):
                        need(p[0] in ("Main.mid", "ClipDescription.xml") or p[1] == q[1], p[0])
                else:
                    same(x, y, inside)
            elif x[1] != y[1]:
                leaf(x, y, path)
            else:
                count["files kept to the byte"] += 1
        for z in extra:
            added(z, path)

    def added(node, path):
        need(node[1] is None, "a new file", node[0])
        if path[-1:] == ["Main.ssn"] and len(path) == 4:
            need(any(p.split()[0] == node[0][:-4] for p in after), "an unwanted section", node[0])
        else:
            need(len(path) == 5 and node[0][:-4] in TRACKS, "an unwanted node", node[0])
        # A new track is built like one of the same kind that the original has.
        for x, s in [(node, path[-1])] if node[0].endswith(".pdc") else [(x, node[0]) for x in node[2] if x[1] is None]:
            c = Clip(x)
            like = [k[TRACKS.index(x[0][:-4])] for k in old.sections.values() if TRACKS.index(x[0][:-4]) in k]
            need(any(c.ppq == o.ppq and masked(c.xml, "new") == masked(o.xml, "new") and setup(c.tracks[0]) == setup(o.tracks[0]) for o in like), s, x[0], "is like no other")
            need(not any(others(t, 0, 1 << 40) for t in c.tracks[1:]), s, x[0], "holds more than music")
            count["tracks added"] += 1
        count["nodes added"] += 1

    def leaf(x, y, path):
        name = x[0]
        if name == "Main.mid" or name.endswith(".mid"):
            need(isTempo, "/".join(path), name, "changed without a new tempo")
            a, b = midi(x[1]), midi(y[1])
            need(a[:2] == b[:2] and [setup(t) for t in a[2]] == [setup(t) for t in b[2]], "/".join(path), name)
            need([[e for e in t[1] if e[1] != 0xFF51] for t in a[2]] == [[e for e in t[1] if e[1] != 0xFF51] for t in b[2]], "/".join(path), name)
        elif name == "SceneDescription.xml" and len(path) == 5 or name == "SessionDescription.xml" and len(path) == 4:
            a, b = x[1].split(b"\r\n"), y[1].split(b"\r\n")
            need([l for l in b if l in a] == a and all(l.startswith(b"  <RESOURCE ") for l in b if l not in a), "/".join(path), name, "more than new lines")
        elif name == "SceneDescription.xml" and path == ["Main.ssn", "SongStyle1.scn"]:
            a, b = x[1].split(b"\r\n"), y[1].split(b"\r\n")
            need(isName and len(a) == len(b) and [i for i in range(len(a)) if a[i] != b[i]] == [2], "/".join(path), name)
        elif name == "StageDescription.xml" and not path or name == "ClipDescription.xml" and len(path) == 3:
            need(isTempo and masked(x[1], "tempo") == masked(y[1], "tempo"), "/".join(path), name)
        else:
            raise Bad("/".join(path + [name]) + " changed")
        count["files changed as asked"] += 1

    def clip(s, t):
        a, b = old.sections[s][t], new.sections[s][t]
        need((a.kind, a.ppq) == (b.kind, b.ppq) or len(b.tracks) > 1 and a.ppq == b.ppq, s, t, "MIDI head")
        need(setup(a.tracks[0]) == setup(b.tracks[0]), s, TRACKS[t], "set-up bar")
        need(isTempo or [e for e in a.tracks[0][1] if e[1] == 0xFF51] == [e for e in b.tracks[0][1] if e[1] == 0xFF51], s, TRACKS[t], "tempo")
        need(masked(a.xml, "clip") == masked(b.xml, "clip"), s, TRACKS[t], "description")
        need(len(b.tracks) >= len(a.tracks), s, TRACKS[t], "patterns gone")
        for c, (x, y) in enumerate(zip(a.table, b.table)):
            need(y in (x, want["tables"][s][c] if s in want["tables"] and want["tables"][s] else x), s, TRACKS[t], CHORDS[c], "goes to an odd chord variation")
        def part(where, cv):
            p = where.get("%s %d" % (s, cv))
            return (p["bars"], p["tracks"][t]) if p else None
        for k, (x, y) in enumerate(zip(a.tracks[1:], b.tracks[1:]), 1):
            if part(before, k) == part(after, k) and a.plays(k)[0]:
                need(x[0] == y[0], s, TRACKS[t], k, "was not edited, but its bytes changed")
                count["patterns kept to the byte"] += 1
            if a.length[k - 1] <= b.length[k - 1]:
                need(others(x, 0, 1 << 40) == others(y, 0, 1 << 40), s, TRACKS[t], k, "other events")
            else:
                need(others(x, a.start, b.length[k - 1]) == others(y, a.start, b.length[k - 1]), s, TRACKS[t], k, "other events")

    same(["", None, old.root], ["", None, new.root], [])


def asShown(style, s, chord, part):
    return style.mix(s, chord) == asked_of(part)


def fits(style, s, chord, part):
    lengths = [c.length[c.table[chord] - 1] for c in style.sections[s].values() if c.plays(c.table[chord])[0]]
    return not lengths or max(lengths) <= part["bars"] * 1536 * part["beats"] // part["unit"]


def asked_of(part):
    return {t: (plain([[n[0], n[1] - n[0], n[2], n[3]] for n in d["notes"]]), d["controls"]) for t, d in enumerate(part["tracks"]) if d["notes"]} if part else {}


def main(folder):
    count, kinds, bad = collections.Counter(), collections.Counter(), 0
    for f in sorted(x[:-5] for x in os.listdir(folder) if x.endswith(".json")):
        a, b = (open(os.path.join(folder, f + e), "rb").read() for e in (".old", ".new"))
        want = json.load(open(os.path.join(folder, f + ".json")))
        try:
            check(Style(a), Style(b), want, count)
            need(bool(want["changed"]) == (a != b), "says what changed")
        except (Bad, KeyError, ValueError, IndexError, ET.ParseError) as e:
            bad += 1
            if bad <= 12:
                print(f, want["kinds"], type(e).__name__, e)
        count["styles"] += 1
        kinds.update(set(want["kinds"]))
    print("%d of %d styles are right" % (count["styles"] - bad, count["styles"]))
    print(", ".join("%s %d" % x for x in sorted(count.items())))
    print(", ".join("%s %d" % x for x in sorted(kinds.items())))
    return 1 if bad or not count["styles"] else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
