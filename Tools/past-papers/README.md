# Past-paper pack (ADR-017)

Builds the **private** past-paper listening pack from the learner's own TOPIK recordings. The pack holds official exam audio and text, so it is git-ignored (`PrivatePack/`) and only copied into builds made on this Mac. CI, clones and GitHub Releases never contain it, and the app then hides the feature.

## Inputs (all git-ignored, under `ContentSources/`)

- `past-papers/<paper>.src.txt`: questions 4-50, options and scripts, cleaned from the transcript PDF. Format in its first line.
- `past-papers/<paper>.clips.txt`: start and end second of each item in the paper's MP3.
- `topik/keys/<paper>.txt`: the 50 official answers (정답 및 배점표).

## Clip times

Each answer pause in the exam recording is about 10 seconds, so long silences mark the end of an item: one pause after questions 4-20, two after each pair 21-50 (the pair's recording plays twice). List them with:

```sh
ffmpeg -i Listening83th.mp3 -af silencedetect=noise=-40dB:d=1.5 -f null - 2>&1 | grep silence_
```

A clip runs from the end of the previous item's last pause to the start of its own first pause, so it keeps the spoken instructions as in the exam. Check the boundaries against a transcript before shipping a paper.

## Build

```sh
Tools/past-papers/build-pack.py 83-II-listening ~/Downloads/Helper/83th/Listening83th.mp3
Tools/install-iphone.sh
```
