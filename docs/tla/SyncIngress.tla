-------------------------- MODULE SyncIngress ----------------------------
(*
 * SyncIngress: the LAN/星闪 project-sync receiver, i.e. the only path by which
 * another device can put bytes on this device without the model asking.
 *
 * Receiver states (ProjectSync.ets):
 *   idle        - no listener, no connection
 *   listening   - server.listen(0.0.0.0:4519), six-digit code on screen
 *   handshaken  - hello matched the code, manifest accepted
 *   receiving   - file/chunk frames land in the shared staging directory
 *   committed   - done received, staging renamed into the workspace
 *   aborted     - bad code, bad size, bad chunk index, error frame, peer gone
 *
 * The model deliberately keeps the implementation's weak points visible:
 *   - `connect` starts a new SyncSession per connection while the listener is
 *     still open, all sharing one code and one staging directory;
 *   - the sessions blob is imported as soon as it is assembled, before the
 *     file transfer commits;
 *   - only the hello frame checks the code.
 *
 * Reverse-engineered from:
 *   entry/src/main/ets/common/ProjectSync.ets      (SyncReceiver, SyncSession)
 *   entry/src/main/ets/common/NearLinkSync.ets     (same SyncSession)
 *   entry/src/main/ets/view/SyncSheet.ets          (onSessions -> importSessions)
 *   entry/src/main/ets/model/ChatModel.ets         (importSessions)
 *)

EXTENDS Naturals, TLC

CONSTANTS Files

VARIABLES
  listening,   \* the TCP/星闪 listener is open
  conns,       \* transport connections accepted so far
  state,       \* c1/c2 -> none | connected | accepted | aborted | done
  staged,      \* files currently assembled in the shared staging directory
  committed,   \* files renamed into the workspace
  imported,    \* the sessions blob reached the local session store
  sessionsEarly \* a session was imported before its files committed

vars == << listening, conns, state, staged, committed, imported, sessionsEarly >>

Peers == {"c1", "c2"}

Init ==
  /\ listening = FALSE
  /\ conns = {}
  /\ state = [ p \in Peers |-> "none" ]
  /\ staged = {}
  /\ committed = {}
  /\ imported = FALSE
  /\ sessionsEarly = FALSE

\* "开始接收": close any old receiver, recreate staging, show a fresh code.
Open ==
  /\ ~listening
  /\ listening' = TRUE
  /\ conns' = {}
  /\ state' = [ p \in Peers |-> "none" ]
  /\ staged' = {}
  /\ imported' = FALSE
  /\ sessionsEarly' = FALSE
  /\ UNCHANGED << committed >>

\* The connect handler unconditionally starts a session for every incoming
\* connection; it never rejects a second one while the first is active.
Connect(p) ==
  /\ listening
  /\ p \notin conns
  /\ conns' = conns \cup {p}
  /\ state' = [ state EXCEPT ![p] = "connected" ]
  /\ UNCHANGED << listening, staged, committed, imported, sessionsEarly >>

\* hello with the right six-digit code.
HelloOK(p) ==
  /\ state[p] = "connected"
  /\ state' = [ state EXCEPT ![p] = "accepted" ]
  /\ UNCHANGED << listening, conns, staged, committed, imported, sessionsEarly >>

\* hello with a wrong code: deny, then finish() closes the listener.
HelloBad(p) ==
  /\ state[p] = "connected"
  /\ state' = [ state EXCEPT ![p] = "aborted" ]
  /\ listening' = FALSE
  /\ staged' = {}
  /\ UNCHANGED << conns, committed, imported, sessionsEarly >>

\* file/chunk frames are written to the shared staging tree. Only the hello
\* frame checked the code, and nothing serialises two accepted sessions.
SendFile(p, f) ==
  /\ state[p] = "accepted"
  /\ f \in Files
  /\ f \notin staged
  /\ staged' = staged \cup {f}
  /\ UNCHANGED << listening, conns, state, committed, imported, sessionsEarly >>

\* The sessions blob is handed to ChatModel.importSessions the moment it is
\* assembled, long before the file transfer reaches `done`.
SessionsBlob(p) ==
  /\ state[p] = "accepted"
  /\ imported' = TRUE
  /\ sessionsEarly' = (sessionsEarly \/ (state[p] # "done"))
  /\ UNCHANGED << listening, conns, state, staged, committed >>

\* done: every manifest entry was staged, so the tree is renamed in. The
\* listener closes after the single transfer.
Complete(p) ==
  /\ state[p] = "accepted"
  /\ staged = Files
  /\ committed' = committed \cup Files
  /\ state' = [ state EXCEPT ![p] = "done" ]
  /\ listening' = FALSE
  /\ imported' = TRUE
  /\ UNCHANGED << conns, staged, sessionsEarly >>

\* Any frame error: finish(error) removes staging and closes the listener.
Fail(p) ==
  /\ state[p] = "accepted"
  /\ state' = [ state EXCEPT ![p] = "aborted" ]
  /\ listening' = FALSE
  /\ staged' = {}
  /\ UNCHANGED << conns, committed, imported, sessionsEarly >>

\* Peer went away before `done` (peerClosed -> finish -> staging removed).
PeerClose(p) ==
  /\ state[p] \in {"connected", "accepted"}
  /\ state' = [ state EXCEPT ![p] = "aborted" ]
  /\ listening' = FALSE
  /\ staged' = {}
  /\ UNCHANGED << conns, committed, imported, sessionsEarly >>

\* The user taps "停止接收" or the sheet disappears.
Stop ==
  /\ listening
  /\ listening' = FALSE
  /\ UNCHANGED << conns, state, staged, committed, imported, sessionsEarly >>

Next ==
  \/ Open
  \/ \E p \in Peers : Connect(p)
  \/ \E p \in Peers : HelloOK(p)
  \/ \E p \in Peers : HelloBad(p)
  \/ \E p \in Peers, f \in Files : SendFile(p, f)
  \/ \E p \in Peers : SessionsBlob(p)
  \/ \E p \in Peers : Complete(p)
  \/ \E p \in Peers : Fail(p)
  \/ \E p \in Peers : PeerClose(p)
  \/ Stop

Spec == Init /\ [][Next]_vars

\* ---------------------------------------------------------------------------
\* Safety properties (Sync-safe.cfg).
\* ---------------------------------------------------------------------------

\* A wrong code closes the port: the receiver cannot be guessed at repeatedly
\* inside one open window. (Holds by construction of HelloBad.)
DeniedGuessClosesPort ==
  (state["c1"] = "aborted" \/ state["c2"] = "aborted") => ~listening

\* A session import only ever happens while a connection exists. (Holds.)
ImportRequiresConnection == imported => conns # {}

\* `done` only commits a complete manifest. (Holds by the guard on Complete.)
DoneOnlyWithAllFiles ==
  \A p \in Peers : state[p] = "done" => Files \subseteq committed

\* ---------------------------------------------------------------------------
\* Properties the design claims that the implementation violates.
\* ---------------------------------------------------------------------------

\* "One receiver hands its single connection to one session." There is no
\* second-connection guard, so two sessions share the code and the staging
\* directory. (Violated: Connect c1, HelloOK c1, Connect c2, HelloOK c2.)
SingleSession ==
  ~(state["c1"] = "accepted" /\ state["c2"] = "accepted")

\* "Sessions travel with the project and land when it lands." The v2 sessions
\* blob is imported before the file transfer commits. (Violated: SessionsBlob.)
SessionsOnlyAfterFiles == ~sessionsEarly

=============================================================================
