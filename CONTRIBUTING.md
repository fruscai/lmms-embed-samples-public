# Contributing to lmms-embed-samples

Check the patch series against the pinned LMMS revision `067c3ad4`. The command below lists the files touched by each patch without applying it. After a build, move a disposable sample out of reach and reopen the embedded project. Report the instrument type and whether it still plays.

From the repository root, run the following check in a POSIX shell.

```sh
bash -n package-app.sh && git apply --stat patches/*.patch
```

## What to include in a change

Use a short self-recorded sample and a disposable project. Reopen the result with the original sample unavailable, then compare the rendered length and playback with the baseline.

Include the revision you tested and the first failing step. See [setup and troubleshooting](README.md) and [security guidance](SECURITY.md).
