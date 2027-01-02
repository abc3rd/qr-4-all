# Sequence advance fix + Test scan (2027-01-01)
Root cause: 8s hold keyed on last_seen; Purpose scan refreshed last_seen, re-arming hold forever when tapping fast. Fix: hold keyed on sequence_last_advanced_at, 3s, Purpose no refresh, gate no pre-stamp.
Email/SMS/call are Sequence 1-10 slot kinds; they open scanner's own app (mailto/sms/tel), no server send, Twilio suspended.
Test scan = read-only qr_selftest simulation, pass/fail card, no fake analytics.
