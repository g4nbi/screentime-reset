# H12 compiler-clone transport (A13 targets)

The direct `_ANEDaemonConnection loadModel:` path used by lara-f2 is rejected on
A13/H12 devices (iPhone12,1 / iPhone12,3 / iPhone12,5 / iPhone12,8, iPad12,1 /
iPad12,2). The daemon answers `replied=1 suc=0 ph=0x0`, so
`krw_load_benign_model()` never returns a program handle and the slide pin aborts
with `KRW_ERROR SLIDE_FAIL code=-7`.

Terminus solves this with a **compiler-clone transport** (`sources/krw/transport.m`):
the ANE compiler service is asked to compile a tiny `h12g` MLIR envelope. As a
side effect the service copies the sibling `carrier.H12.espresso.hwx` into
`aned`'s trusted clone directory, and the carrier is then loaded from there
without a client sandbox token.

This patch ports that path into `lara/kexploit/libkrw.m`:

* `krw_sysctl_str()` / `krw_is_h12_machine()` — detect A13 targets.
* `krw_clone_mlir()` — decodes the pinned 1917-byte envelope, retargets `h14g`
  to `h12g`, and downgrades the MPS dialect varint `0x1d` → `0x1b` on 24A446
  (the 24A446 compiler ships dialect 1.3.13 and rejects newer envelopes).
* `krw_clone_hydrate()` — after the cloned carrier loads, calls
  `updateModelAttributes:state:programHandle:...` and attaches the
  `_ANEProgramForEvaluation` / `_ANEProgramIOSurfacesMapper` objects to the
  `_ANEModel`, exactly like Terminus' `KRWHydrateClonedModel`. Without this the
  handle is unusable for `sel0`.
* `krw_clone_load()` — builds the `.anepackage`, compiles the envelope, loads
  the cloned carrier with the 9-argument reply block, hydrates it, and retries
  on transient ANE resource errors (54 / 6) up to 5 times.
* `krw_emit_and_load()` dispatches to `krw_clone_load()` when `gCloneMode` is
  set; `krw_unload_model_obj()` unloads through `_ANEClient`
  `unloadModel:options:qos:error:` in the same mode.
* `krw_init_open()` enables clone mode on A13 machines when `_ANEClient` is
  present and logs the selected transport.

Terminus only enables this route for `iPhone12,1/24B156`,
`iPhone12,3/24B156` and `iPhone12,8/24A446|24B156`. Because the rejection is a
property of the A13 ANE, lara-f2 enables it for every A13 machine, which covers
`iPhone12,1/24A446` as well.

## Expected log

```
[libkrw] transport=h12-compiler-clone machine=iPhone12,1 build=24A446
[libkrw] krb clone compile ok=1 path=.../carrier.H12.espresso.hwx err=none
[libkrw] krb clone load attempt 0 w=0 ok=1 hyd=1 ph=0x... err=none
[libkrw] pin: benign ph=0x...
```

Failure points and what they mean:

| Log | Meaning |
|---|---|
| `clone compile ok=0 ... err=...` | Compiler service rejected the envelope (MPS dialect or arch). |
| `clone load attempt ... ok=1 hyd=0` | Carrier loaded but model hydration failed; `sel0` would return zeros. |
| `clone load attempt ... ok=0 ... err=...` | Load refused by aned; check the printed error chain. |
| `transport=direct` | Machine was not recognised as A13, or `_ANEClient` was not found. |

## Reference

* `g4nbi/Terminus` — `sources/krw/transport.m` (`loadH12ClonedModelData:`,
  `KRWHydrateClonedModel`, `KRWH12CloneMLIR`).
* `Ping-2o/ios-offsets-db` — signed lara profile `iphone12,1-24a446.json`
  (`ane_hwx_cpu_subtype = 3`, 68/68 offsets, 4 slide-pin candidates).
