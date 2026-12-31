----------------------------- MODULE UsageIndex -----------------------------
(***************************************************************************)
(* How UpTo counts tokens (UsageIndexer.swift, UsageStore.swift).           *)
(*                                                                         *)
(* An agent appends records to a session file while UpTo reads it. One      *)
(* model response can appear in several records, and its token count can     *)
(* only grow. Meanwhile UpTo can crash, two scans can overlap, and the file *)
(* can be compressed under a new name or rewritten without its oldest       *)
(* lines. Through all of this:                                              *)
(*                                                                         *)
(*   NeverOvercounts   no response is ever counted above its true size      *)
(*   NothingSkipped    whatever the saved cursor says was read is counted   *)
(*   EventuallyExact   once the agent stops, every count becomes exact      *)
(*                                                                         *)
(* The constants switch off one safeguard each. UsageIndex.cfg has all of   *)
(* them on and passes. The other .cfg files each turn one off, and TLC      *)
(* finds the resulting miscount.                                            *)
(***************************************************************************)
EXTENDS Naturals, Sequences, FiniteSets

CONSTANTS
    Responses,          \* identities of model responses
    MaxTokens,          \* largest token count of a response
    MaxRecords,         \* records the agent writes in total
    MaxDisruptions,     \* crashes, compressions and rewrites, together
    Scanners,           \* scans that may overlap
    MergeByResponse,    \* merge records of one response; FALSE adds them up
    WaitForNewline,     \* leave a half-written last line for later
    CheckFingerprint    \* notice that a file was rewritten in place

VARIABLES
    file,         \* complete lines: sequence of [id, tokens, serial]
    halfWritten,  \* the line being written, or NoLine
    fileName,     \* changes when the file is compressed into a new one
    written,      \* number of records ever started
    trueSize,     \* response -> its largest count so far, in the file or dropped from it
    disruptions,
    counted,      \* the index: response -> tokens
    cursor,       \* the index: [name, offset, print]
    scan          \* scanner -> its position and unsaved records, lost in a crash

vars == <<file, halfWritten, fileName, written, trueSize, disruptions, counted, cursor, scan>>

NoLine == [id |-> "none", tokens |-> 0, serial |-> 0]
Idle   == [active |-> FALSE, name |-> 0, offset |-> 0, unsaved |-> <<>>, print |-> 0]

Max(a, b) == IF a >= b THEN a ELSE b
Largest(S) == IF S = {} THEN 0 ELSE CHOOSE x \in S : \A y \in S : y <= x

(* Size of a response, as far as the current file tells. *)
InFile(id) == Largest({file[i].tokens : i \in {j \in 1..Len(file) : file[j].id = id}})

(* The bytes before an offset. A record's serial stands for its unique ids and times. *)
Fingerprint(offset) == IF offset \in 1..Len(file) THEN file[offset].serial ELSE 0

Init ==
    /\ file = <<>> /\ halfWritten = NoLine /\ fileName = 1
    /\ written = 0 /\ disruptions = 0
    /\ trueSize = [id \in Responses |-> 0]
    /\ counted = [id \in Responses |-> 0]
    /\ cursor = [name |-> 0, offset |-> 0, print |-> 0]
    /\ scan = [s \in Scanners |-> Idle]

-----------------------------------------------------------------------------
(* The agent *)

StartLine ==
    /\ halfWritten = NoLine /\ written < MaxRecords
    /\ \E id \in Responses, tokens \in 1..MaxTokens :
         /\ tokens >= trueSize[id]
         /\ halfWritten' = [id |-> id, tokens |-> tokens, serial |-> written + 1]
    /\ written' = written + 1
    /\ UNCHANGED <<file, fileName, trueSize, disruptions, counted, cursor, scan>>

FinishLine ==
    /\ halfWritten /= NoLine
    /\ file' = Append(file, halfWritten)
    /\ halfWritten' = NoLine
    /\ trueSize' = [trueSize EXCEPT ![halfWritten.id] = Max(@, halfWritten.tokens)]
    /\ UNCHANGED <<fileName, written, disruptions, counted, cursor, scan>>

(* Codex replaces an old session file with a compressed copy. *)
Compress ==
    /\ disruptions < MaxDisruptions /\ halfWritten = NoLine /\ file /= <<>>
    /\ fileName' = fileName + 1
    /\ disruptions' = disruptions + 1
    /\ UNCHANGED <<file, halfWritten, written, trueSize, counted, cursor, scan>>

(* The file is rewritten under the same name without its first line. *)
DropFirstLine ==
    /\ disruptions < MaxDisruptions /\ halfWritten = NoLine /\ Len(file) > 1
    /\ \A s \in Scanners : ~scan[s].active
    /\ file' = Tail(file)
    /\ disruptions' = disruptions + 1
    /\ UNCHANGED <<halfWritten, fileName, written, trueSize, counted, cursor, scan>>

-----------------------------------------------------------------------------
(* UpTo *)

ResumePoint ==
    IF /\ cursor.name = fileName
       /\ cursor.offset <= Len(file)
       /\ CheckFingerprint => cursor.print = Fingerprint(cursor.offset)
    THEN cursor.offset ELSE 0

HasNews == cursor.name /= fileName \/ ResumePoint < Len(file) \/ cursor.offset > Len(file)

Begin(s) ==
    /\ ~scan[s].active /\ HasNews
    /\ scan' = [scan EXCEPT ![s] =
         [active |-> TRUE, name |-> fileName, offset |-> ResumePoint, unsaved |-> <<>>,
          print |-> Fingerprint(ResumePoint)]]
    /\ UNCHANGED <<file, halfWritten, fileName, written, trueSize, disruptions, counted, cursor>>

ReadLine(s) ==
    /\ scan[s].active /\ scan[s].offset < Len(file)
    /\ LET next == scan[s].offset + 1 IN
       scan' = [scan EXCEPT ![s].offset = next,
                            ![s].unsaved = Append(@, file[next]),
                            ![s].print = file[next].serial]
    /\ UNCHANGED <<file, halfWritten, fileName, written, trueSize, disruptions, counted, cursor>>

(* Without WaitForNewline, a scan takes the half-written line for a whole one. It can't be
   parsed, so nothing is counted, but the cursor moves past it. *)
ReadHalfLine(s) ==
    /\ ~WaitForNewline
    /\ scan[s].active /\ scan[s].offset = Len(file) /\ halfWritten /= NoLine
    /\ scan' = [scan EXCEPT ![s].offset = @ + 1, ![s].print = halfWritten.serial]
    /\ UNCHANGED <<file, halfWritten, fileName, written, trueSize, disruptions, counted, cursor>>

RECURSIVE Merge(_, _)
Merge(counts, records) ==
    IF records = <<>> THEN counts
    ELSE LET r == Head(records)
             new == IF MergeByResponse THEN Max(counts[r.id], r.tokens) ELSE counts[r.id] + r.tokens
         IN Merge([counts EXCEPT ![r.id] = new], Tail(records))

(* One transaction: the counts and the cursor that covers them. A scan saves its progress
   whenever it likes, but never before it has read something or reached the end. *)
Commit(s) ==
    /\ scan[s].active
    /\ scan[s].unsaved /= <<>> \/ scan[s].offset >= Len(file)
    /\ counted' = Merge(counted, scan[s].unsaved)
    /\ cursor' = [name |-> scan[s].name, offset |-> scan[s].offset, print |-> scan[s].print]
    /\ scan' = [scan EXCEPT ![s] = Idle]
    /\ UNCHANGED <<file, halfWritten, fileName, written, trueSize, disruptions>>

Crash ==
    /\ disruptions < MaxDisruptions
    /\ \E s \in Scanners : scan[s].active
    /\ scan' = [s \in Scanners |-> Idle]
    /\ disruptions' = disruptions + 1
    /\ UNCHANGED <<file, halfWritten, fileName, written, trueSize, counted, cursor>>

-----------------------------------------------------------------------------
Step(s) == Begin(s) \/ ReadLine(s) \/ ReadHalfLine(s) \/ Commit(s)
Next == StartLine \/ FinishLine \/ Compress \/ DropFirstLine \/ Crash \/ \E s \in Scanners : Step(s)

Fairness ==
    /\ WF_vars(FinishLine)
    /\ \A s \in Scanners : /\ WF_vars(Begin(s))
                           /\ WF_vars(ReadLine(s))
                           /\ WF_vars(Commit(s) /\ scan[s].offset >= Len(file))

Spec == Init /\ [][Next]_vars /\ Fairness

-----------------------------------------------------------------------------
TypeOK ==
    /\ counted \in [Responses -> Nat]
    /\ cursor.offset \in Nat
    /\ \A s \in Scanners : scan[s].offset \in Nat

NeverOvercounts == \A id \in Responses : counted[id] <= trueSize[id]

NothingSkipped ==
    (cursor.name = fileName /\ cursor.offset <= Len(file) /\ cursor.print = Fingerprint(cursor.offset))
        => \A i \in 1..cursor.offset : counted[file[i].id] >= file[i].tokens

(* Every line in the file ends up counted, and stays counted. *)
EventuallyExact == <>[](\A id \in Responses : counted[id] >= InFile(id))
=============================================================================
