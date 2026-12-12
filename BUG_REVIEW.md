# Pwnagotchi — Functional Bug Review

Scope: core Python package under `pwnagotchi/` (agent, epoch, automata, identity,
bettercap, grid, mesh, fs, log, plugins, utils, ui web/state). Hardware display
drivers under `ui/hw/` were not individually audited.

> Written against the 2.9.5.5 tree (commit `65a2df38`). It has not been re-checked against
> the current `noai` code: line numbers have moved and some findings may already be fixed.

Findings are ordered by severity. Each entry has a concrete fix suggestion.

---

## HIGH — wrong behaviour in normal operation

### H1. Version comparison is lexicographic on strings (missed updates)
**File:** `pwnagotchi/utils.py:15-19`

```python
def parse_version(version):
    return tuple(version.split('.'))   # tuple of STRINGS
```

`parse_version` (imported as `version_to_tuple`) is used in
`plugins/default/auto-update.py:48-50` to compare versions:

```python
local  = version_to_tuple(info['current'])
remote = version_to_tuple(latest_ver)
if remote > local:
    ...
```

Because the elements are strings, comparison is lexicographic:
`('1','9','0') > ('1','10','0')` is **True** (`'9' > '1'`). So `1.9.0` is treated
as *newer* than `1.10.0`, and the auto-updater silently stops offering updates once
a minor/patch number reaches two digits.

**Fix:** convert numeric components to ints (and tolerate suffixes like `1.2.3a`):

```python
def parse_version(version):
    parts = []
    for p in version.split('.'):
        num = ''.join(c for c in p if c.isdigit())
        parts.append(int(num) if num else 0)
    return tuple(parts)
```

---

### H2. `StatusFile.newer_then_*` drop the day component
**File:** `pwnagotchi/utils.py:674-681`

```python
def newer_then_minutes(self, minutes):
    return self._updated is not None and ((datetime.now() - self._updated).seconds / 60) < minutes

def newer_then_hours(self, hours):
    return self._updated is not None and ((datetime.now() - self._updated).seconds / (60 * 60)) < hours
```

`timedelta.seconds` only holds the sub-day remainder (0–86399); the whole-days part
lives in `.days`. A file updated 25 h ago yields `.seconds == 3600`, i.e. it looks
like it was updated 1 hour ago. `auto-update.py:211` uses `newer_then_hours(interval)`
to throttle update checks, so after a day idle the throttle misbehaves.

**Fix:** use `total_seconds()`:

```python
def newer_then_minutes(self, minutes):
    return self._updated is not None and ((datetime.now() - self._updated).total_seconds() / 60) < minutes

def newer_then_hours(self, hours):
    return self._updated is not None and ((datetime.now() - self._updated).total_seconds() / 3600) < hours
```

---

### H3. Corrupted-key recovery never retries; leaves `priv_key = None`
**File:** `pwnagotchi/identity.py:25-64`

The `while True:` loop is meant to regenerate keys if loading fails (see comment at
lines 32-33), but the `return` at line 64 is unconditional and sits *outside* the
`try/except`. On a load exception the code deletes the key files and then immediately
returns with `self.priv_key = None`. Later `sign()` (`identity.py:65-70`) dereferences
`self.priv_key` and crashes.

**Fix:** loop back instead of falling through after handling the error:

```python
            except Exception as e:
                logging.exception("error loading keys, maybe corrupted, deleting and regenerating ...")
                try:
                    os.remove(self.priv_path)
                    os.remove(self.pub_path)
                except:
                    pass
                continue   # <-- regenerate on next loop iteration

            # no exception, keys loaded correctly.
            self._view.on_starting()
            return
```

---

### H4. `MemoryFS` ignores the `rsync` setting (always uses rsync)
**File:** `pwnagotchi/fs/__init__.py:113-125`

```python
def __init__(self, mount, disk, size="40M",
             zram=True, zram_alg="lz4", zram_disk_size="100M",
             zram_fs_type="ext4", rsync=True):
    ...
    self.rsync = True      # <-- hardcoded, parameter ignored
```

The constructor receives `rsync=options['rsync']` from `setup_mounts`
(`fs/__init__.py:73`), but then overwrites it with a literal `True`. Setting
`rsync = false` in config has no effect; `sync()` always takes the rsync branch
(`fs/__init__.py:160`).

**Fix:**

```python
    self.rsync = rsync
```

---

### H5. `min_reward` / `max_reward` parsing uses `if/elif` (max never set)
**File:** `pwnagotchi/log.py:124-131`

```python
if key == 'reward':
    reward = float(value)
    self.avg_reward += reward
    if reward < self.min_reward:
        self.min_reward = reward
    elif reward > self.max_reward:
        self.max_reward = reward
```

`min_reward` starts at `1000`, `max_reward` at `-1000`. Every reward is first tested
against `min_reward`; because the branch is `elif`, a reward can update min *or* max
but never be evaluated for both. The first reward is always `< 1000`, so it updates
`min` and the `max` test is skipped — `max_reward` can stay at `-1000`. Reported
session max reward is wrong.

**Fix:** use two independent `if`s:

```python
    if reward < self.min_reward:
        self.min_reward = reward
    if reward > self.max_reward:
        self.max_reward = reward
```

---

### H6. `run_once` unpacks kwargs as positional
**File:** `pwnagotchi/plugins/__init__.py:26-32`

```python
def run_once(pqueue, event_name, *args, **kwargs):
    ...
    pqueue.process_event(event_name, *args, *kwargs)   # <-- *kwargs
```

`*kwargs` spreads the dict's **keys** as positional arguments. Any `on_loaded`
handler declared with keyword parameters receives the key strings instead of values.

**Fix:**

```python
    pqueue.process_event(event_name, *args, **kwargs)
```

---

### H7. `PluginEventQueue._worker_thread` is `None`; `__del__` crashes
**File:** `pwnagotchi/plugins/__init__.py:34-52`

```python
self._worker_thread = threading.Thread.__init__(self, daemon=True)  # returns None
...
def __del__(self):
    self.keep_going = False
    self._worker_thread.join()   # AttributeError: 'NoneType' has no 'join'
```

`Thread.__init__` returns `None`, so `_worker_thread` is `None`. The class already
*is* a `Thread`, so it should join itself.

**Fix:**

```python
def __init__(self, plugin_name):
    try:
        threading.Thread.__init__(self, daemon=True)
        ...
def __del__(self):
    self.keep_going = False
    try:
        self.join()
    except RuntimeError:
        pass
    if self.load_handler:
        self.load_handler.join()
```

---

## MEDIUM — latent or edge-case bugs

### M1. `grid.advertise` operator-precedence bug
**File:** `pwnagotchi/grid.py:39-40`

```python
def advertise(enabled=True):
    return call("/mesh/%s" % 'true' if enabled else 'false')
```

`%` binds tighter than the conditional, so this is
`call(("/mesh/%s" % 'true') if enabled else 'false')`. `advertise(False)` would call
`call('false')`, hitting `…/api/v1false` instead of `…/api/v1/mesh/false`. Currently
only `advertise(True)` is called (`mesh/utils.py:49`), so it's latent — but wrong.

**Fix:**

```python
    return call("/mesh/%s" % ('true' if enabled else 'false'))
```

---

### M2. `load_config` boot-config merge is a no-op
**File:** `pwnagotchi/utils.py:120-129`

```python
if os.path.exists(args.user_config):
    merge_config(boot_conf, args.user_config)   # both are PATH STRINGS
print("installing new %s to %s ...", boot_conf, args.user_config)  # print + %s args
shutil.move(boot_conf, args.user_config)
```

`merge_config` expects two dicts; here it gets two filename strings, so it returns
immediately and merges nothing — the existing user config is then overwritten by the
`shutil.move`. The `print(..., a, b)` on the next line also uses logging-style
arguments with `print`, so it emits the format string followed by a tuple instead of
interpolating.

**Fix:** load both files, merge the parsed dicts, write the result; and use `%`
formatting (or an f-string) for the print.

---

### M3. `remove_whitelisted` strips a character set, not a suffix
**File:** `pwnagotchi/utils.py:34-36`

```python
normalized_handshake = normalize(os.path.basename(handshake).rstrip('.pcap'))
```

`str.rstrip('.pcap')` removes any trailing run of characters in the set
`{'.','p','c','a'}`, not the literal `.pcap` suffix. A file like `MyCafeAP.pcap`
loses trailing `a/c/p/.` from the real name, weakening whitelist matching.

**Fix:**

```python
base = os.path.basename(handshake)
if base.endswith('.pcap'):
    base = base[:-5]
normalized_handshake = normalize(base)
```

---

### M4. `State` mutable default argument + inconsistent locking
**File:** `pwnagotchi/ui/state.py:4-20`

```python
def __init__(self, state={}):     # mutable default shared across instances
    self._state = state
```

All `State()` objects created without an explicit `state` share one dict. Also
`add_element`/`remove_element` mutate `self._state`/`self._changes` without taking
`self._lock`, while `set`/`get`/`items`/`changes` do — a race.

**Fix:** `def __init__(self, state=None): self._state = state or {}` and wrap
`add_element`/`remove_element` bodies in `with self._lock:`.

---

### M5. `_fetch_stats` uses an undefined/stale session on error
**File:** `pwnagotchi/agent.py:309-339`

If `self.session()` raises, `s` is never assigned on the first pass (NameError in the
following block, caught but noisy) or is stale data from a previous iteration on later
passes. `_update_advertisement(s)` then advertises stale info.

**Fix:** `continue` to the next loop iteration when the session fetch fails:

```python
try:
    s = self.session()
except Exception as err:
    logging.error("[agent:_fetch_stats] self.session: %s" % repr(err))
    time.sleep(5)
    continue
```

---

### M6. `mark_message` aborts with a non-error status
**File:** `pwnagotchi/ui/web/handler.py:207-209`

```python
if not grid.is_connected():
    abort(200)
```

`flask.abort(200)` raises `LookupError` (200 has no registered error handler),
producing a 500. Return a redirect/empty 200 response instead:

```python
if not grid.is_connected():
    return redirect("/inbox")
```

---

## LOW — nits / robustness

- **`log.py:269`** — `requests_log.prpagate = False` is a typo for `propagate`; the
  intended suppression of the `requests` logger never happens.
- **`log.py:321`** — `archive_filename.replace('gz', 'log')` replaces *every* `gz`
  substring in the path, not just the extension. Use `os.path.splitext` /
  `archive_filename[:-3] + ".log"`.
- **`mesh/utils.py:86-87`** — closest peer is set to the *first* peer returned, not
  the one with the strongest RSSI; `Peer.is_closer` (`mesh/peer.py:88`) is unused.
- **`mesh/peer.py:26-28`** — on a timestamp-parse error, `first_met/first_seen/
  prev_seen` are assigned strings instead of `datetime` objects (inconsistent type vs
  the success path). `Peer.update` also never refreshes `last_channel`.
- **`utils.py:683-695`** — `StatusFile.update`: when `_format == 'json'` and
  `data is None`, it writes a plain timestamp string into a file later read with
  `json.load`, which will then fail to parse.
- **`__init__.py:58-71`** — `mem_usage` assumes `MemTotal/MemFree/Buffers/Cached` are
  all present; missing any leaves a local unbound (NameError). Initialize to 0 first.

---

## Notes
- `ui/web/handler.py` already contains "FIX B5" markers (thread spawning), so some
  prior hardening has been applied; the items above were not yet addressed.
- Severity reflects likelihood of being hit in normal use: H1, H2, H4, H5 affect
  everyday update/sync/stat behaviour; H3, H6, H7 trigger on specific paths
  (corrupted keys, plugin (un)load).
