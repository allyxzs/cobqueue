       >>source format free
identification division.
program-id. CQSUM.
data division.
linkage section.
01 item-number binary-long-long signed.
01 current-result binary-long-long signed.
01 next-result binary-long-long signed.
01 handler-status binary-long.
procedure division using item-number current-result next-result
                         handler-status.
    *> Deterministic business handler. The queue owns transaction/commit.
    move 0 to handler-status
    compute next-result = current-result + item-number
        on size error move 1 to handler-status
    end-compute
    goback.
