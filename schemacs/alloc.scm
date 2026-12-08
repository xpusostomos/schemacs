(define-library (schemacs alloc)
  ;; GNU Emacs's `src/alloc.c', so far as this tree needs its counters.
  ;;
  ;; `benchmark.el' reads two of alloc.c's DEFVAR_INTs: `gcs-done' and
  ;; `gc-elapsed'.  Emacs keeps them as C variables that the collector
  ;; updates as it runs; this tree asks Guile's own collector instead,
  ;; so the two are procedures that answer a *live reading* at the
  ;; moment they are called (a named representation departure - there is
  ;; no C variable to read, and a plain Scheme variable would be a stale
  ;; copy of a moving counter).
  ;;
  ;; `(gc-stats)' is `(ice-9 time)''s; `gc-times' counts collections and
  ;; `gc-time-taken' is in microseconds, so `gc-elapsed' converts to the
  ;; seconds Emacs documents.
  ;;
  ;; The rest of alloc.c - `garbage-collect' (which this tree has never
  ;; needed), the memory-use info, `memory-info' and the pure storage
  ;; machinery - is not carried.

  (import (scheme base)
          (only (guile) gc-stats))

  (export gcs-done gc-elapsed)

  (begin

    (define (gcs-done)
      ;; GNU Emacs's `gcs-done' (`alloc.c'), "Total number of garbage
      ;; collections done so far."
      (let ((entry (assq 'gc-times (gc-stats))))
        (if entry (cdr entry) 0)))

    (define (gc-elapsed)
      ;; GNU Emacs's `gc-elapsed' (`alloc.c'), "Accumulated time spent
      ;; in garbage collection, in seconds."
      (let ((entry (assq 'gc-time-taken (gc-stats))))
        (/ (if entry (cdr entry) 0) 1000000.0)))))
