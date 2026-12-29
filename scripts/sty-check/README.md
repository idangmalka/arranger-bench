# A second opinion on the style writer

A separate reader for Korg `.STY` banks, written from `docs/KORG-STY-FORMAT.md` and the bytes, not from the app's code. It shares
nothing with the app, so a mistake would have to be made twice to go unseen. Python 3, standard library only. No bank is included.

```sh
scripts/sty-check/run.sh BANKS WORK            # about 10 minutes on a busy Mac and 180 MB for 505 styles
REPRO=1 scripts/sty-check/run.sh BANKS WORK    # only one edit for each fault found so far (repro.jsonl), in seconds
python3 -IB scripts/sty-check/styread.py FILE.STY...    # what this reader finds in a bank, and every rule it breaks
```

`BANKS` is a folder of `.STY` files, `WORK` one for the results. `repro.jsonl` names styles of the public set the format notes describe.
`SHOW=20` lists more of each kind of difference. No line after `--- differences` means that none was found.

- `styread.py`, `oc31.py`: the reader and the decompression.
- `plan.py`: chooses edits from this reader's view of the banks.
- `Tests/BenchCoreTests/SecondReaderTests.swift`: carries them out with the app's writer. It judges nothing, and is skipped in a normal test run.
- `compare.py`: checks the results, both what was asked for and that nothing else changed. For bars that are inserted, cut or duplicated, and for
  copies between styles, it works out from the original what each note and controller has to be, and that the app said what stayed behind.
