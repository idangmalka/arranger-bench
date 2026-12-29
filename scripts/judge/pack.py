"""Writes the trees of trees.c as Sources/BenchCore/KorgJudgeTable.swift:  python3 pack.py model.txt > KorgJudgeTable.swift

First for every sign how many places it is cut at, and these. Then for every tree 31 questions (sign, place) and 32 answers."""
import base64, struct, sys

SIGNS, DEPTH = 51, 5
trees, cuts = [], [set() for _ in range(SIGNS)]
for line in open(sys.argv[1]):
    v = line.split()
    tree = {int(v[i]): (int(v[i + 1]), float(v[i + 2]), int(v[i + 3]), int(v[i + 4])) for i in range(0, len(v), 5)}
    trees.append(tree)
    for sign, place, left, _ in tree.values():
        if left: cuts[sign].add(place)
cuts = [sorted(c) for c in cuts]
out = bytearray()
for c in cuts: out += bytes([len(c)]) + b"".join(struct.pack("<f", x) for x in c)
for tree in trees:
    questions, answers = [(0, 255)] * (2 ** DEPTH - 1), [0.0] * 2 ** DEPTH
    def fill(node, at, depth):
        sign, value, left, right = tree[node]
        if depth == DEPTH: answers[at - len(questions)] = value
        else:
            # A branch that ends early gives the same answer everywhere below.
            if left: questions[at] = (sign, cuts[sign].index(value))
            fill(left or node, 2 * at + 1, depth + 1); fill(right or node, 2 * at + 2, depth + 1)
    fill(0, 0, 0)
    for q in questions: out += bytes(q)
    for a in answers: out += struct.pack("<h", round(a * 32767))
text = base64.b64encode(out).decode()
print("extension KorgJudge {")
print("    /// The trees, as `Table` reads them: only limits and weights, no sound. Learned with scripts/judge from the uncompressed recordings in half the banks of one")
print("    /// large set, put through the encoder, from 12,000 made-up sounds, and from 532 compressed recordings of that half that have an uncompressed copy.")
print('    static let trees = """')
for i in range(0, len(text), 240): print("    " + text[i:i + 240])
print('    """\n}')
