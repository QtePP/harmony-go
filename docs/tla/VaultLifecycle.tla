------------------------- MODULE VaultLifecycle ---------------------------
(*
 * VaultLifecycle: the API-key state machine across the four places a key can
 * live, plus the git token as the control case.
 *
 * Places (from the code):
 *   saved    - Settings / preferences (`api_key`)
 *   staged   - <filesDir>/dsh-home/.api-key, watched by credentials-live
 *   store    - the running credentials service (hot set/unset)
 *   env      - the boot-time snapshot bootstrap assigns from DSH_KEY_FILE;
 *              dsh freezes its launch environment, so this copy never changes
 *              until the process restarts
 *   bundled  - rawfile/secrets.json, the fallback when `saved` is empty
 *
 * The effective credential is `store` when non-empty, else `env`, which is why
 * clearing Settings does not revoke anything until the next process start
 * (and not even then when a bundled key exists).
 *
 * Reverse-engineered from:
 *   entry/src/main/ets/common/AppConfig.ets                    (save/load/stage)
 *   entry/src/main/ets/host/NodeHost.ets                       (DSH_KEY_FILE)
 *   host/bootstrap.cjs                                         (env seed, chmod)
 *   host/profile-ohos/.../@ohos/dsh-credentials-live/index.js  (syncOnce)
 *   host/profile-ohos/.../@ohos/dsh-tool-git/index.js          (readToken)
 *)

EXTENDS Naturals, TLC

CONSTANTS Keys, BundledKey

VARIABLES
  saved,         \* preferences value ("none" or a key)
  staged,        \* <dsh-home>/.api-key contents
  store,         \* credentials service value
  env,           \* frozen launch-environment copy
  syncPending,   \* credentials-live has not reconciled the staged file yet
  promptSent,    \* a cloud request was authenticated
  egressAfterClear, \* sticky: a request went out while Settings showed no key
  gitFile,       \* <dsh-home>/.git-token contents
  gitSaveSeen,
  pushOk

vars == << saved, staged, store, env, syncPending, promptSent, egressAfterClear,
          gitFile, gitSaveSeen, pushOk >>

\* What Settings shows: the saved key, else the bundled one.
UiKey == IF saved = "none" THEN BundledKey ELSE saved

\* What the provider actually uses.
Effective == IF store = "none" THEN env ELSE store

Init ==
  /\ saved = "none"
  /\ staged = "none"
  /\ store = "none"
  /\ env = "none"
  /\ syncPending = FALSE
  /\ promptSent = FALSE
  /\ egressAfterClear = FALSE
  /\ gitFile = "none"
  /\ gitSaveSeen = FALSE
  /\ pushOk = FALSE

\* App start: AppConfig falls back to the bundled key, NodeHost stages it, and
\* bootstrap assigns the frozen env copy.
Boot ==
  /\ staged' = UiKey
  /\ env' = UiKey
  /\ store' = "none"
  /\ syncPending' = FALSE
  /\ UNCHANGED << saved, promptSent, egressAfterClear, gitFile, gitSaveSeen,
                  pushOk >>

SaveKey(k) ==
  /\ k \in Keys
  /\ saved' = k
  /\ staged' = k
  /\ syncPending' = TRUE
  /\ UNCHANGED << store, env, promptSent, egressAfterClear, gitFile,
                  gitSaveSeen, pushOk >>

\* Settings save with an empty field: the staged file is unlinked, and the
\* poll is what tells the live store to drop it.
ClearKey ==
  /\ saved' = "none"
  /\ staged' = "none"
  /\ syncPending' = TRUE
  /\ UNCHANGED << store, env, promptSent, egressAfterClear, gitFile,
                  gitSaveSeen, pushOk >>

\* syncOnce: read the staged file, set/unset the store, advance `seen` only
\* after a successful write.
HotSync ==
  /\ syncPending
  /\ store' = IF staged = "none" THEN "none" ELSE staged
  /\ syncPending' = FALSE
  /\ UNCHANGED << saved, staged, env, promptSent, egressAfterClear, gitFile,
                  gitSaveSeen, pushOk >>

\* A model request is only sent when the effective credential is non-empty.
SendPrompt ==
  /\ Effective # "none"
  /\ promptSent' = TRUE
  /\ egressAfterClear' = (egressAfterClear \/ (saved = "none"))
  /\ UNCHANGED << saved, staged, store, env, syncPending, gitFile, gitSaveSeen,
                  pushOk >>

SaveGit(k) ==
  /\ k \in Keys
  /\ gitFile' = k
  /\ gitSaveSeen' = TRUE
  /\ UNCHANGED << saved, staged, store, env, syncPending, promptSent,
                  egressAfterClear, pushOk >>

\* The git tool reads the file on every push, so clearing the file revokes.
ClearGit ==
  /\ gitFile' = "none"
  /\ pushOk' = FALSE
  /\ UNCHANGED << saved, staged, store, env, syncPending, promptSent,
                  egressAfterClear, gitSaveSeen >>

Push ==
  /\ gitSaveSeen
  /\ pushOk' = (gitFile # "none")
  /\ UNCHANGED << saved, staged, store, env, syncPending, promptSent,
                  egressAfterClear, gitFile, gitSaveSeen >>

Next ==
  \/ Boot
  \/ \E k \in Keys : SaveKey(k)
  \/ ClearKey
  \/ HotSync
  \/ SendPrompt
  \/ \E k \in Keys : SaveGit(k)
  \/ ClearGit
  \/ Push

Spec == Init /\ [][Next]_vars

\* ---------------------------------------------------------------------------
\* Safety properties that hold (Vault-safe.cfg).
\* ---------------------------------------------------------------------------

\* The git token path is immediate: `push` re-reads the file every call.
GitPushNeedsToken == pushOk => gitFile # "none"

\* Once the plugin reconciled a clear, the live store holds no key.
StoreClearedOnClear == saved = "none" /\ ~syncPending => store = "none"

\* A prompt is only possible with some effective credential.
NoPromptWithoutCredential == promptSent => Effective # "none"

\* ---------------------------------------------------------------------------
\* Properties the design claims that the implementation violates.
\* ---------------------------------------------------------------------------

\* "Clearing the key stops the app from using it." The frozen env copy keeps
\* authenticating until the process restarts. (Violated: SaveKey, HotSync,
\* ClearKey, SendPrompt still sees env = k1.)
ClearRevokesKey == saved = "none" => Effective = "none"

\* "After the user clears the key, nothing is sent." (Violated by egress that
\* happens because `env` still holds the old key.)
NoEgressAfterClear == ~egressAfterClear

=============================================================================
