----------------------------- MODULE RefreshGate -----------------------------
(***************************************************************************)
(* When refreshes run (RefreshGate and Poller in Poller.swift).             *)
(*                                                                         *)
(* A timer, the refresh button, and opening the popover all ask for a       *)
(* refresh, at any moment, including while one is running.                  *)
(*                                                                         *)
(*   OneAtATime      two refreshes never overlap, so memory use is bounded  *)
(*   NothingLost     every request is followed by a refresh that started    *)
(*                   after it, so what is shown is never older than the ask *)
(*   NoBacklog       however many requests arrive, at most one more refresh *)
(*                   is waiting                                             *)
(***************************************************************************)
EXTENDS Naturals

CONSTANT MaxRequests

VARIABLES
    isRunning, isRequestedAgain,   \* the fields of the Swift struct
    runs,                          \* refreshes running at this moment
    requested,                     \* number of the latest request
    covers,                        \* latest request the current refresh started after
    served                         \* latest request a finished refresh started after

vars == <<isRunning, isRequestedAgain, runs, requested, covers, served>>

Init ==
    /\ isRunning = FALSE /\ isRequestedAgain = FALSE
    /\ runs = 0 /\ requested = 0 /\ covers = 0 /\ served = 0

(* request() returned TRUE: the caller starts a refresh. *)
RequestWhenIdle ==
    /\ requested < MaxRequests /\ ~isRunning
    /\ isRunning' = TRUE
    /\ requested' = requested + 1
    /\ runs' = runs + 1
    /\ covers' = requested + 1
    /\ UNCHANGED <<isRequestedAgain, served>>

(* request() returned FALSE. *)
RequestWhenRunning ==
    /\ requested < MaxRequests /\ isRunning
    /\ isRequestedAgain' = TRUE
    /\ requested' = requested + 1
    /\ UNCHANGED <<isRunning, runs, covers, served>>

(* The refresh ends and finish() decides whether to run again. *)
Finish ==
    /\ runs > 0
    /\ served' = covers
    /\ isRunning' = isRequestedAgain
    /\ isRequestedAgain' = FALSE
    /\ IF isRequestedAgain THEN runs' = runs /\ covers' = requested
                           ELSE runs' = runs - 1 /\ covers' = covers
    /\ UNCHANGED requested

Next == RequestWhenIdle \/ RequestWhenRunning \/ Finish
Spec == Init /\ [][Next]_vars /\ WF_vars(Finish)

OneAtATime == runs <= 1 /\ (isRunning <=> runs = 1)
NoBacklog == isRequestedAgain => isRunning
NothingLost == \A n \in 1..MaxRequests : (requested >= n) ~> (served >= n)
=============================================================================
