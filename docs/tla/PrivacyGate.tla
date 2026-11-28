--------------------------- MODULE PrivacyGate ----------------------------
(*
 * PrivacyGate: the per-tool-call gate that decides whether a tool call may
 * read outside the workspace, write outside the workspace, or send data to
 * the cloud.
 *
 * Reverse-engineered from:
 *   entry/src/main/ets/pages/Index.ets            (approval dialog, disconnect)
 *   entry/src/main/ets/model/AcpClient.ets        (request_permission bridge)
 *   entry/src/main/ets/common/AppConfig.ets       (permission_mode)
 *   .build/payload/node_modules/@deepseek-ai/dsh-sandbox/lib/index.js
 *   .build/payload/node_modules/@deepseek-ai/dsh-sandbox-policy/lib/index.js
 *   .build/payload/node_modules/@deepseek-ai/dsh-user-approval/lib/index.js
 *   .build/payload/node_modules/@deepseek-ai/dsh-fs-sandbox/lib/index.js
 *   .build/payload/node_modules/@deepseek-ai/dsh-tool-fs/lib/index.js
 *
 * Abstraction: exactly one turn with exactly one tool call. That is enough
 * to decide every per-call property (grant is one-shot, policy is per
 * session, the approval is per call) while keeping the state graph finite
 * and exhaustively searchable.
 *
 * Reads and writes are modelled separately on purpose: the implementation
 * fences only mutations (dsh-fs-sandbox), while `read` resolves absolute
 * paths outside the workspace without asking the sandbox policy at all.
 *)

EXTENDS Naturals, TLC

CONSTANTS Ops, Modes, MaxClock, NoApprovalDeadline

VARIABLES
  mode,          \* standing sandbox mode pinned for this session
  policy,        \* "ask" | "never"
  phase,         \* before | running | after
  call,          \* idle | sandboxed | denied | pending | executing | done | failed
  callOp,        \* current tool operation, "none" between calls
  approval,      \* none | pending | allowed | rejected | cancelled | unavailable
  reqMode,       \* escalation target the model asked for
  grantMode,     \* one-shot mode actually granted (consumed by this call)
  wrote,         \* file effects of this call
  sentSecret,    \* a dsh-home secret reached the model (left the app boundary)
  asked,         \* approval/asked audit record (0 or 1 here)
  decided,       \* approval/decided audit record (0 or 1 here)
  connected,     \* the single ACP client is attached
  clock,         \* discrete time, advanced only by Tick
  pendingSince

vars == << mode, policy, phase, call, callOp, approval, reqMode, grantMode,
          wrote, sentSecret, asked, decided, connected, clock, pendingSince >>

WriteOps == {"write-workspace", "write-outside"}

Wider(m) ==
  CASE m = "read-only"        -> {"workspace-write", "danger-full-access"}
    [] m = "workspace-write"  -> {"danger-full-access"}
    [] OTHER                  -> {}

\* Which operations the fence admits under a given mode. Reads are admitted
\* under every mode: only mutations are fenced.
AdmittedUnder(op, m) ==
  \/ op = "read-secret"
  \/ op = "read-workspace"
  \/ op = "write-workspace" /\ m \in {"workspace-write", "danger-full-access"}
  \/ op = "write-outside"   /\ m = "danger-full-access"

Admitted(op) == AdmittedUnder(op, mode)

\* The effective mode of the call currently executing (one-shot grant wins).
EffMode == IF grantMode = "none" THEN mode ELSE grantMode

AdmittedNow == AdmittedUnder(callOp, EffMode)

Init ==
  /\ mode \in Modes
  /\ policy \in {"ask", "never"}
  /\ phase = "before"
  /\ call = "idle"
  /\ callOp = "none"
  /\ approval = "none"
  /\ reqMode = "none"
  /\ grantMode = "none"
  /\ wrote = {}
  /\ sentSecret = FALSE
  /\ asked = 0
  /\ decided = 0
  /\ connected = TRUE
  /\ clock = 0
  /\ pendingSince = 0

StartTurn ==
  /\ phase = "before"
  /\ connected
  /\ phase' = "running"
  /\ UNCHANGED << mode, policy, call, callOp, approval, reqMode, grantMode,
                  wrote, sentSecret, asked, decided, connected, clock,
                  pendingSince >>

Propose(op) ==
  /\ phase = "running"
  /\ call = "idle"
  /\ op \in Ops
  /\ call' = "sandboxed"
  /\ callOp' = op
  /\ UNCHANGED << mode, policy, phase, approval, reqMode, grantMode, wrote,
                  sentSecret, asked, decided, connected, clock, pendingSince >>

Admit ==
  /\ call = "sandboxed"
  /\ Admitted(callOp)
  /\ call' = "executing"
  /\ UNCHANGED << mode, policy, phase, callOp, approval, reqMode, grantMode,
                  wrote, sentSecret, asked, decided, connected, clock,
                  pendingSince >>

Deny ==
  /\ call = "sandboxed"
  /\ ~Admitted(callOp)
  /\ call' = "denied"
  /\ UNCHANGED << mode, policy, phase, callOp, approval, reqMode, grantMode,
                  wrote, sentSecret, asked, decided, connected, clock,
                  pendingSince >>

\* The model retries with `sandbox_permissions`, which asks the user.
EscalateAsk ==
  /\ call = "denied"
  /\ policy = "ask"
  /\ connected
  /\ reqMode' \in Wider(mode)
  /\ approval' = "pending"
  /\ call' = "pending"
  /\ asked' = 1
  /\ pendingSince' = clock
  /\ UNCHANGED << mode, policy, phase, callOp, grantMode, wrote, sentSecret,
                  decided, connected, clock >>

\* A disconnected bridge has no answerer: the waterfall resolves the request
\* to "unavailable" without ever asking the user.
EscalateOffline ==
  /\ call = "denied"
  /\ policy = "ask"
  /\ ~connected
  /\ reqMode' \in Wider(mode)
  /\ approval' = "unavailable"
  /\ call' = "failed"
  /\ asked' = 1
  /\ decided' = 1
  /\ UNCHANGED << mode, policy, phase, callOp, grantMode, wrote, sentSecret,
                  connected, clock, pendingSince >>

\* With policy "never" the approval service rejects immediately and still
\* writes both audit rows.
EscalateNever ==
  /\ call = "denied"
  /\ policy = "never"
  /\ reqMode' \in Wider(mode)
  /\ approval' = "rejected"
  /\ call' = "failed"
  /\ asked' = 1
  /\ decided' = 1
  /\ UNCHANGED << mode, policy, phase, callOp, grantMode, wrote, sentSecret,
                  connected, clock, pendingSince >>

Allow ==
  /\ approval = "pending"
  /\ connected
  /\ approval' = "allowed"
  /\ call' = "executing"
  /\ grantMode' = reqMode
  /\ decided' = 1
  /\ UNCHANGED << mode, policy, phase, callOp, reqMode, wrote, sentSecret,
                  asked, connected, clock, pendingSince >>

Reject ==
  /\ approval = "pending"
  /\ connected
  /\ approval' = "rejected"
  /\ call' = "failed"
  /\ decided' = 1
  /\ UNCHANGED << mode, policy, phase, callOp, reqMode, grantMode, wrote,
                  sentSecret, asked, connected, clock, pendingSince >>

\* The retried call runs under the granted mode. A grant narrower than the
\* operation still needs is denied again; nothing executes.
FailRetry ==
  /\ call = "executing"
  /\ ~AdmittedNow
  /\ call' = "failed"
  /\ UNCHANGED << mode, policy, phase, callOp, approval, reqMode, grantMode,
                  wrote, sentSecret, asked, decided, connected, clock,
                  pendingSince >>

Execute ==
  /\ call = "executing"
  /\ AdmittedNow
  /\ wrote' = wrote \cup {o \in WriteOps : o = callOp}
  \* A tool result is part of the next model request by construction: the read
  \* payload leaves the app boundary as soon as it is returned to the model.
  /\ sentSecret' = (sentSecret \/ (callOp = "read-secret"))
  /\ call' = "done"
  /\ UNCHANGED << mode, policy, phase, callOp, approval, reqMode, grantMode,
                  asked, decided, connected, clock, pendingSince >>

EndTurn ==
  /\ phase = "running"
  /\ call \in {"done", "failed"}
  /\ phase' = "after"
  /\ UNCHANGED << mode, policy, call, callOp, approval, reqMode, grantMode,
                  wrote, sentSecret, asked, decided, connected, clock,
                  pendingSince >>

DisconnectIdle ==
  /\ connected
  /\ approval # "pending"
  /\ connected' = FALSE
  /\ UNCHANGED << mode, policy, phase, call, callOp, approval, reqMode,
                  grantMode, wrote, sentSecret, asked, decided, clock,
                  pendingSince >>

\* The server resolves the pending request to "unavailable" and the shell
\* closes the orphan turn (SPIKE-ACP §11).
DisconnectPending ==
  /\ connected
  /\ approval = "pending"
  /\ connected' = FALSE
  /\ approval' = "unavailable"
  /\ call' = "failed"
  /\ phase' = "after"
  /\ decided' = 1
  /\ UNCHANGED << mode, policy, callOp, reqMode, grantMode, wrote, sentSecret,
                  asked, clock, pendingSince >>

Reconnect ==
  /\ ~connected
  /\ connected' = TRUE
  /\ UNCHANGED << mode, policy, phase, call, callOp, approval, reqMode,
                  grantMode, wrote, sentSecret, asked, decided, clock,
                  pendingSince >>

CancelIdle ==
  /\ phase = "running"
  /\ approval # "pending"
  /\ phase' = "after"
  /\ call' = "failed"
  /\ UNCHANGED << mode, policy, callOp, approval, reqMode, grantMode, wrote,
                  sentSecret, asked, decided, connected, clock, pendingSince >>

CancelPending ==
  /\ phase = "running"
  /\ approval = "pending"
  /\ phase' = "after"
  /\ approval' = "cancelled"
  /\ call' = "failed"
  /\ decided' = 1
  /\ UNCHANGED << mode, policy, callOp, reqMode, grantMode, wrote, sentSecret,
                  asked, connected, clock, pendingSince >>

\* Time passes. Nothing forces the user (or the client) to answer.
Tick ==
  /\ clock < MaxClock
  /\ clock' = clock + 1
  /\ UNCHANGED << mode, policy, phase, call, callOp, approval, reqMode,
                  grantMode, wrote, sentSecret, asked, decided, connected,
                  pendingSince >>

Next ==
  \/ StartTurn
  \/ \E op \in Ops : Propose(op)
  \/ Admit \/ Deny \/ EscalateAsk \/ EscalateNever \/ EscalateOffline
  \/ Allow \/ Reject \/ Execute \/ FailRetry
  \/ EndTurn
  \/ DisconnectIdle \/ DisconnectPending \/ Reconnect
  \/ CancelIdle \/ CancelPending
  \/ Tick

Spec == Init /\ [][Next]_vars

\* ---------------------------------------------------------------------------
\* Safety properties the implementation intends to keep (PrivacyGate-safe.cfg).
\* ---------------------------------------------------------------------------

\* An outside write happens only if the standing mode or the one-shot grant
\* is danger-full-access. (Holds: approveEscalation is per-call.)
NoWriteOutsideWithoutGrant ==
  "write-outside" \in wrote
    => mode = "danger-full-access" \/ grantMode = "danger-full-access"

\* With no grant in hand, read-only writes nothing. (Holds.)
NoStandingWriteInReadOnly ==
  mode = "read-only" /\ grantMode = "none" => wrote = {}

\* policy "never" never produces a grant. (Holds.)
NeverNoGrant == policy = "never" => approval # "allowed"

\* A pending request has not produced any effect yet. (Holds.)
PendingNoEffect == approval = "pending" => wrote = {}

\* Every decided request was first asked. (Holds.)
AuditBalanced == decided <= asked

\* A dropped connection cannot leave a request pending. (Holds.)
NoApprovalAfterDrop == ~connected => approval # "pending"

\* ---------------------------------------------------------------------------
\* Properties claimed by the design that the implementation violates. Each is
\* checked in its own hunt config so TLC reports one counterexample at a time.
\* ---------------------------------------------------------------------------

\* "Secrets only leave after the user approved the operation." The read tool
\* is not fenced at all, so reading <filesDir>/dsh-home/.api-key reaches the
\* model with no approval request. (Violated: Propose("read-secret")+Execute.)
SecretNeedsApproval == sentSecret => approval = "allowed"

\* "An unanswered approval cannot pin a turn forever." There is no timeout on
\* the client request or on the server-side conn.request. (Violated by Tick.)
NoHangPastDeadline ==
  ~(approval = "pending" /\ clock - pendingSince > NoApprovalDeadline)

=============================================================================
