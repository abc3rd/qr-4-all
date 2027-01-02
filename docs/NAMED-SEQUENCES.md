# MyQR named sequences + frequency

Brad, 2027-01-01 21:27 EST: current sequence named **Sequence One**;
name each sequence; quick sequence selection; change the sequence on
the code anytime (this / that / the other). Each sequence has steps
1-10 and may have a frequency it runs at.

## How it works

- Dashboard → code → **Sequence 1-10** tab → sequence library on top.
- **Use on this code** = one tap, that named sequence now runs on the
  printed code. Code/destination never changes; scanner place kept.
- **Edit** loads that sequence's steps 1-10 below; **Duplicate** copies
  steps under a new name; **Create sequence** starts from defaults.
- Name + frequency saved per sequence. Frequencies:
  - **Every scan** (default): next step each scan.
  - **Daily / Weekly**: one new step per person per day/week; rescans
    repeat the current step (scan still counted, position unchanged).
  - **Date range**: only runs between the dates; outside, scanners see
    a plain "runs from/through" message, no advance.
  - **Rotate**: each scan takes the next step in rotation for everybody.
- Library is per sandbox (enterprise isolation); every owner gets the
  same standard feature. Existing slots backfill as **Sequence One**,
  active on their code (brad1 included, destination untouched).
- Scanner flow unchanged result-first: Purpose/claim/setup bypass the
  frequency gate; analytics position/funnel read the same scan rows.

## Go-live gate

Migration `20270101213000_qr_named_sequences.sql` after standard
defaults, PR merge + deploy — Brad exact approval. Until then the
dashboard library calls fail soft (empty library) and scan gate is
tolerant; Sequence 1-10 keeps working as today.
