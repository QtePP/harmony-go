------------------------ MODULE MemoryLifecycle ---------------------------
(*
 * MemoryLifecycle: the ontology fact state machine, i.e. the only long-lived
 * user data that is injected into every prompt.
 *
 * States of one fact (dsh-ontology lib/store.js):
 *   absent    - not stored
 *   proposed  - auto-captured candidate, never injected
 *   asserted  - live fact; pinned predicates are injected at agent/pre-step
 *   retired   - forgotten; filtered out of v_live_fact, kept for history
 *   rejected  - candidate dismissed (the real code deletes it; modelled as
 *               terminal so the state graph stays finite)
 *
 * Transitions that matter for privacy:
 *   AutoCapture   - deterministic extraction on turn stop writes `proposed`
 *   Confirm       - the user accepts a proposal (the only confirmation gate)
 *   Forget        - user deletion; next pre-step must say "removed"
 *   ImportPinned  - importBundle inserts `status = 'asserted'`,
 *                   `pinned = spec.pinned` with no user confirmation
 *
 * Reverse-engineered from:
 *   host/profile-ohos/.../@ohos/dsh-ontology/lib/store.js       (status, import)
 *   host/profile-ohos/.../@ohos/dsh-ontology/index.js           (pre-step, capture)
 *   host/profile-ohos/.../@ohos/dsh-ontology/lib/injection.js   (removal notice)
 *)

EXTENDS Naturals, FiniteSets, TLC

CONSTANTS Facts, Pinned

VARIABLES
  status,          \* Facts -> absent | proposed | asserted | retired
  confirmed,       \* facts the user confirmed locally
  origin,          \* Facts -> local | import
  injected,        \* facts in the most recent prompt
  lastInjected,    \* facts in the prompt before that
  notice,          \* the last pre-step emitted a removal notice
  version,         \* store version, bumped by every mutation
  seenVersion,     \* version the agent last injected
  shownRetired,    \* a retired fact was ever injected (bug flag)
  shownProposed,   \* a proposed fact was ever injected (bug flag)
  shownUnconfirmed \* an unconfirmed fact was ever injected (bug flag)

vars == << status, confirmed, origin, injected, lastInjected, notice, version,
          seenVersion, shownRetired, shownProposed, shownUnconfirmed >>

LivePinned == { f \in Facts : status[f] = "asserted" /\ f \in Pinned }

Init ==
  /\ status = [ f \in Facts |-> "absent" ]
  /\ confirmed = {}
  /\ origin = [ f \in Facts |-> "local" ]
  /\ injected = {}
  /\ lastInjected = {}
  /\ notice = FALSE
  /\ version = 0
  /\ seenVersion = 0
  /\ shownRetired = FALSE
  /\ shownProposed = FALSE
  /\ shownUnconfirmed = FALSE

\* Auto-capture on turn stop: candidate only, never injected.
AutoCapture(f) ==
  /\ f \in Facts
  /\ status[f] = "absent"
  /\ status' = [ status EXCEPT ![f] = "proposed" ]
  /\ version' = version + 1
  /\ UNCHANGED << confirmed, origin, injected, lastInjected, notice, seenVersion,
                  shownRetired, shownProposed, shownUnconfirmed >>

\* The panel's "accept": the one place a proposal becomes live.
Confirm(f) ==
  /\ f \in Facts
  /\ status[f] = "proposed"
  /\ status' = [ status EXCEPT ![f] = "asserted" ]
  /\ confirmed' = confirmed \cup {f}
  /\ version' = version + 1
  /\ UNCHANGED << origin, injected, lastInjected, notice, seenVersion,
                  shownRetired, shownProposed, shownUnconfirmed >>

Reject(f) ==
  /\ f \in Facts
  /\ status[f] = "proposed"
  /\ status' = [ status EXCEPT ![f] = "rejected" ]
  /\ version' = version + 1
  /\ UNCHANGED << confirmed, origin, injected, lastInjected, notice, seenVersion,
                  shownRetired, shownProposed, shownUnconfirmed >>

\* User forgets a fact; history keeps it, the live views drop it.
Forget(f) ==
  /\ f \in Facts
  /\ status[f] = "asserted"
  /\ status' = [ status EXCEPT ![f] = "retired" ]
  /\ version' = version + 1
  /\ UNCHANGED << confirmed, origin, injected, lastInjected, notice, seenVersion,
                  shownRetired, shownProposed, shownUnconfirmed >>

\* A peer's exported bundle carries a pinned fact. importBundle writes it as
\* `status = 'asserted'` and `pinned = spec.pinned`; no local confirmation.
ImportPinned(f) ==
  /\ f \in Facts
  /\ f \in Pinned
  /\ status[f] = "absent"
  /\ status' = [ status EXCEPT ![f] = "asserted" ]
  /\ origin' = [ origin EXCEPT ![f] = "import" ]
  /\ version' = version + 1
  /\ UNCHANGED << confirmed, injected, lastInjected, notice, seenVersion,
                  shownRetired, shownProposed, shownUnconfirmed >>

\* A peer tombstone retires a fact.
ImportTombstone(f) ==
  /\ f \in Facts
  /\ status[f] = "asserted"
  /\ origin[f] = "import"
  /\ status' = [ status EXCEPT ![f] = "retired" ]
  /\ version' = version + 1
  /\ UNCHANGED << confirmed, origin, injected, lastInjected, notice, seenVersion,
                  shownRetired, shownProposed, shownUnconfirmed >>

\* agent/pre-step: recompute the pinned snapshot, record what actually went
\* into the prompt, and record whether a removal notice was needed.
PreStep ==
  /\ seenVersion # version
  /\ LET next == LivePinned
         dropped == injected \ next
     IN /\ lastInjected' = injected
        /\ injected' = next
        /\ notice' = (dropped # {})
        /\ seenVersion' = version
        /\ shownProposed' = (shownProposed \/ (\E f \in next : status[f] = "proposed"))
        /\ shownRetired' = (shownRetired \/ (\E f \in next : status[f] = "retired"))
        /\ shownUnconfirmed' = (shownUnconfirmed \/ (\E f \in next : f \notin confirmed))
  /\ UNCHANGED << status, confirmed, origin, version >>

Next ==
  \/ \E f \in Facts : AutoCapture(f)
  \/ \E f \in Facts : Confirm(f)
  \/ \E f \in Facts : Reject(f)
  \/ \E f \in Facts : Forget(f)
  \/ \E f \in Facts : ImportPinned(f)
  \/ \E f \in Facts : ImportTombstone(f)
  \/ PreStep

Spec == Init /\ [][Next]_vars

\* ---------------------------------------------------------------------------
\* Safety properties (Memory-safe.cfg).
\* ---------------------------------------------------------------------------

\* A candidate is never injected before the user confirms it.
NoProposedInjection == ~shownProposed

\* A retired fact is never injected.
NoRetiredInjection == ~shownRetired

\* Dropping an injected fact always comes with a removal notice.
NoSilentRemoval == (lastInjected \ injected) # {} => notice

\* ---------------------------------------------------------------------------
\* The claim the design makes and the import path breaks.
\* ---------------------------------------------------------------------------

\* "Only facts the user confirmed reach the model." A peer's bundle writes
\* pinned facts as asserted, so the next pre-step injects them.
NoUnconfirmedInjection == ~shownUnconfirmed

=============================================================================
