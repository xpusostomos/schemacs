;;; inotify.scm --- Inotify file notification backend -*- scheme -*-
;;
;; A port of GNU Emacs's `src/inotify.c'. The kernel interface itself
;; is `(scheme-utils inotify)' - inotify_init1/add_watch/rm_watch and
;; the event-buffer parser - which is installed alongside the editor;
;; what this file ports is everything around it: the watch table with
;; Emacs's (descriptor . id) identity, the aspect/mask mappings, the
;; conversion of a kernel event into the Lisp event
;;
;;     ((WD . ID) ASPECTS NAME COOKIE) + CALLBACK
;;
;; and the piece Emacs leaves to its C event loop: registering the fd
;; with the front end. Emacs adds the fd to `input_wait_mask' and reads
;; it in `inotify_callback', which stores each event in `kbd_buffer';
;; the endpoint here is `inotify-wait-descriptors' (the terminal's
;; `select' watches it, as it watches process descriptors) plus
;; `inotify-service-ready!', and a 0.2 s timer while watches exist for
;; the Gtk front end, which services process output from a timer for
;; the same reason.
;;
;; **Named departures**:
;;
;;   * Emacs converts an event into a `FILE_NOTIFY_EVENT' in
;;     `kbd_buffer', dispatched later by the command loop through
;;     `file-notify-handle-event'. This tree has no generic input-event
;;     queue, so the callback is called directly from the service
;;     point - which is where process filters and sentinels already run
;;     (inside the command loop's read). The callback therefore may not
;;     assume it runs at command-loop top level.
;;   * Event names are decoded by `pointer->string' (UTF-8) where Emacs
;;     uses `DECODE_FILE'. A file name that is not valid UTF-8 is
;;     decoded as replacement characters.
;;   * Errors are `error' signals with the C's messages; this tree has
;;     no `define-error', so there is no `file-notify-error' condition
;;     type to catch by name (the tree's standing departure, see
;;     DEPARTURES.md).
;;--------------------------------------------------------------

(define-library (schemacs inotify)
  (import
    (scheme base)
    (rename (scheme-utils inotify)
            (inotify-init1 %sys-init1)
            (inotify-add-watch %sys-add-watch)
            (inotify-remove-watch %sys-rm-watch)
            (inotify-read-events %sys-read-events))
    (only (scheme-utils inotify)
          inotify-event-wd inotify-event-mask
          inotify-event-name
          IN-NONBLOCK IN-CLOEXEC
          IN-ACCESS IN-MODIFY IN-ATTRIB IN-CLOSE-WRITE IN-CLOSE-NOWRITE
          IN-OPEN IN-MOVED-FROM IN-MOVED-TO IN-CREATE IN-DELETE
          IN-DELETE-SELF IN-MOVE-SELF IN-UNMOUNT IN-Q-OVERFLOW IN-IGNORED
          IN-ALL-EVENTS IN-ISDIR IN-ONLYDIR IN-DONT-FOLLOW
          IN-MASK-ADD IN-EXCL-UNLINK IN-MOVE IN-CLOSE)
    (only (schemacs core timer) run-at-time cancel-timer)
    (only (schemacs fns) delete)
    (only (guile) close-fdes logand logior))

  (export inotify-add-watch inotify-rm-watch inotify-valid-p
          inotify-wait-descriptors inotify-service-ready! inotify-service!
          inotify-watches-exist? inotify-ensure-service-timer!
          mask-to-aspects aspect-to-inotifymask)

  (begin

    ;;----------------------------------------------------------------
    ;; The watch table - `watch_list'
    ;;----------------------------------------------------------------
    ;;
    ;; An alist keyed by the *inotify* watch descriptor (the integer
    ;; `wd'), whose value is the list of watches sharing it:
    ;;
    ;;     (WD . ((ID FILENAME CALLBACK MASK) ...))
    ;;
    ;; sorted by ID. Emacs's `DESCRIPTOR' Lisp object is `wd', and its
    ;; returned watch descriptor is the pair `(wd . id)' - two callers
    ;; that add a watch for the same file share `wd' and are told
    ;; apart by the ID.

    (define %inotifyfd #f)
    (define %watch-list '())

    (define (%find-descriptor descriptor)
      ;; `find_descriptor': the sublist whose car is DESCRIPTOR's entry,
      ;; or #f.
      (let loop ((tail %watch-list))
        (cond ((null? tail) #f)
              ((equal? (caar tail) descriptor) (car tail))
              (else (loop (cdr tail))))))

    ;;----------------------------------------------------------------
    ;; Aspects and masks - `mask_to_aspects', `symbol_to_inotifymask'
    ;;----------------------------------------------------------------

    (define (mask-to-aspects mask)
      ;; The C conses each aspect onto the front in this textual order,
      ;; so the answer is the reverse of the tests below.
      (let ((aspects '()))
        (define (add! bit sym)
          (when (not (= 0 (logand mask bit)))
            (set! aspects (cons sym aspects))))
        (add! IN-ACCESS 'access)
        (add! IN-ATTRIB 'attrib)
        (add! IN-CLOSE-WRITE 'close-write)
        (add! IN-CLOSE-NOWRITE 'close-nowrite)
        (add! IN-CREATE 'create)
        (add! IN-DELETE 'delete)
        (add! IN-DELETE-SELF 'delete-self)
        (add! IN-MODIFY 'modify)
        (add! IN-MOVE-SELF 'move-self)
        (add! IN-MOVED-FROM 'moved-from)
        (add! IN-MOVED-TO 'moved-to)
        (add! IN-OPEN 'open)
        (add! IN-IGNORED 'ignored)
        (add! IN-ISDIR 'isdir)
        (add! IN-Q-OVERFLOW 'q-overflow)
        (add! IN-UNMOUNT 'unmount)
        aspects))

    (define (symbol-to-inotifymask symb)
      (cond
       ((eq? symb 'access) IN-ACCESS)
       ((eq? symb 'attrib) IN-ATTRIB)
       ((eq? symb 'close-write) IN-CLOSE-WRITE)
       ((eq? symb 'close-nowrite) IN-CLOSE-NOWRITE)
       ((eq? symb 'create) IN-CREATE)
       ((eq? symb 'delete) IN-DELETE)
       ((eq? symb 'delete-self) IN-DELETE-SELF)
       ((eq? symb 'modify) IN-MODIFY)
       ((eq? symb 'move-self) IN-MOVE-SELF)
       ((eq? symb 'moved-from) IN-MOVED-FROM)
       ((eq? symb 'moved-to) IN-MOVED-TO)
       ((eq? symb 'open) IN-OPEN)
       ((eq? symb 'move) IN-MOVE)
       ((eq? symb 'close) IN-CLOSE)
       ((eq? symb 'dont-follow) IN-DONT-FOLLOW)
       ((eq? symb 'onlydir) IN-ONLYDIR)
       ((eq? symb 'ignored) IN-IGNORED)
       ((eq? symb 'unmount) IN-UNMOUNT)
       ((or (eq? symb #t) (eq? symb 'all-events)) IN-ALL-EVENTS)
       (else (error "Unknown aspect ~a" symb))))

    (define (aspect-to-inotifymask aspect)
      ;; A list (or nil) of aspects, or a single aspect.
      (if (or (pair? aspect) (null? aspect))
          (let loop ((xs aspect) (mask 0))
            (if (null? xs)
                mask
                (loop (cdr xs) (logior mask (symbol-to-inotifymask (car xs))))))
          (symbol-to-inotifymask aspect)))

    ;;----------------------------------------------------------------
    ;; The watch table's operations - `add_watch' and friends
    ;;----------------------------------------------------------------

    (define (%add-watch wd filename imask callback)
      ;; `add_watch': store (ID FILENAME CALLBACK MASK) under WD in ID
      ;; order, assigning the smallest unused ID, and answer
      ;; `(WD . ID)'.
      (let ((entry (%find-descriptor wd)))
        (if entry
            (let* ((watches (cdr entry))
                   (id (let loop ((ws watches) (i 0))
                         (if (null? ws)
                             i
                             (if (not (= (caar ws) i))
                                 i
                                 (loop (cdr ws) (+ i 1))))))
                   (watch (list id filename callback imask)))
              ;; "Insert the newly-assigned ID into the previously-
              ;; discovered gap, which is possibly at the end of the
              ;; list. Inserting it there keeps the list sorted."
              (let loop ((prev #f) (ws watches))
                (cond ((null? ws)
                       (if prev
                           (set-cdr! prev (list watch))
                           (set-cdr! entry (list watch))))
                      ((> (caar ws) id)
                       (if prev
                           (set-cdr! prev (cons watch ws))
                           (set-cdr! entry (cons watch ws))))
                      (else (loop ws (cdr ws)))))
              (cons wd id))
            (begin
              (set! %watch-list
                    (cons (cons wd (list (list 0 filename callback imask)))
                          %watch-list))
              (cons wd 0)))))

    (define (%remove-descriptor entry invalid-p)
      ;; `remove_descriptor': remove the descriptor ENTRY names (its car
      ;; is the wd), optionally telling inotify first, and close the
      ;; instance when the last watch goes.
      (let ((wd (car entry))
            (rm-error #f))
        (unless invalid-p
          (when (< (%sys-rm-watch %inotifyfd wd) 0)
            (set! rm-error #t)))
        (set! %watch-list (delete entry %watch-list))
        (when (null? %watch-list)
          (when %inotifyfd
            (close-fdes %inotifyfd)
            (set! %inotifyfd #f)))
        (when rm-error
          (error "Could not rm watch"))))

    (define (%remove-watch descriptor id)
      ;; `remove_watch': find the descriptor entry, drop the watch with
      ;; ID, and drop the descriptor when it has no watches left.
      (let ((entry (%find-descriptor descriptor)))
        (when entry
          (let loop ((prev #f) (ws (cdr entry)))
            (when (pair? ws)
              (if (eqv? (caar ws) id)
                  (begin
                    (if prev
                        (set-cdr! prev (cdr ws))
                        (set-cdr! entry (cdr ws)))
                    (when (null? (cdr entry))
                      (%remove-descriptor entry #f)))
                  (loop ws (cdr ws))))))))

    ;;----------------------------------------------------------------
    ;; Reading events - `inotify_callback'
    ;;----------------------------------------------------------------

    (define (%inotifyevent-to-event watch ev)
      ;; `inotifyevent_to_event': the Lisp event list for WATCH, or #f
      ;; when the kernel mask is not one the watch asked for. IGNORED,
      ;; Q-OVERFLOW, ISDIR and UNMOUNT are always reported.
      (let ((watch-mask (list-ref watch 3))
            (ev-mask (inotify-event-mask ev)))
        (if (and (= 0 (logand watch-mask ev-mask))
                 (= 0 (logand ev-mask (logior IN-IGNORED IN-Q-OVERFLOW
                                              IN-ISDIR IN-UNMOUNT))))
            #f
            (let ((name (or (inotify-event-name ev) (cadr watch))))
              (list (cons (inotify-event-wd ev) (car watch))
                    (mask-to-aspects ev-mask)
                    name
                    (cdr (assq 'cookie ev)))))))

    (define (inotify-service!)
      ;; Read every queued event and hand each to the callbacks -
      ;; `inotify_callback' without the `kbd_buffer_store_event' step.
      ;; Answers the number of events handled.
      (if (not %inotifyfd)
          0
          (let ((count 0))
            (let drain ()
              ;; A callback may have removed the last watch, which
              ;; closes the descriptor (`remove_descriptor'); stop
              ;; reading rather than ask a closed fd.
              (if (not %inotifyfd)
                  count
                  (let ((events (%sys-read-events %inotifyfd)))
                    (if (null? events)
                        count
                    (begin
                      (for-each
                       (lambda (ev)
                         (let ((entry (%find-descriptor (inotify-event-wd ev))))
                           (when entry
                             (let ((watches (cdr entry)))
                               (for-each
                                (lambda (watch)
                                  (let ((event (%inotifyevent-to-event watch ev)))
                                    (when event
                                      (set! count (+ count 1))
                                      (apply (list-ref watch 2) event))))
                                watches))
                             ;; "If event was removed automatically: Drop
                             ;; it from watch list."
                             (when (not (= 0 (logand (inotify-event-mask ev)
                                                     IN-IGNORED)))
                               (%remove-descriptor entry #t)))))
                       events)
                      (drain)))))))))

    (define (inotify-service-ready! ready)
      ;; What `select' said about our descriptors. Answers the number of
      ;; events handled.
      (if (and %inotifyfd (memv %inotifyfd ready))
          (inotify-service!)
          0))

    (define (inotify-wait-descriptors)
      ;; The readable descriptors the terminal's `select' watches - the
      ;; inotify half of Emacs's `compute_input_wait_mask'.
      (if %inotifyfd (list %inotifyfd) '()))

    (define (inotify-watches-exist?)
      (pair? %watch-list))

    (define %notify-poll-delay 0.2)
    (define %notify-poll-timer #f)

    (define (inotify-ensure-service-timer!)
      ;; The Gtk front end services process output from a timer because
      ;; it has no `select'; the same timer drains this fd there. The
      ;; terminal gets it too as a backstop (its `select' handles the
      ;; ordinary case). Emacs itself needs neither: its event loop
      ;; waits on the fd.
      (unless %notify-poll-timer
        (set! %notify-poll-timer
              (run-at-time %notify-poll-delay %notify-poll-delay
                           (lambda ()
                             (inotify-service!)
                             (unless (inotify-watches-exist?)
                               (when %notify-poll-timer
                                 (cancel-timer %notify-poll-timer))
                               (set! %notify-poll-timer #f)))))))

    ;;----------------------------------------------------------------
    ;; The DEFUNs - `inotify-add-watch', `inotify-rm-watch',
    ;; `inotify-valid-p'
    ;;----------------------------------------------------------------

    (define (inotify-add-watch filename aspect callback)
      "Add a watch for FILE-NAME to inotify.
Return a watch descriptor (WD . ID)."
      (let ((imask (aspect-to-inotifymask aspect)))
        (when (not %inotifyfd)
          (let ((fd (%sys-init1 (logior IN-NONBLOCK IN-CLOEXEC))))
            (when (< fd 0)
              (error "File watching is not available"))
            (set! %inotifyfd fd)
            (set! %watch-list '())))
        (let ((wd (%sys-add-watch %inotifyfd filename
                                      (logior imask IN-MASK-ADD IN-EXCL-UNLINK))))
          (when (< wd 0)
            (error "Could not add watch for file ~a" filename))
          (inotify-ensure-service-timer!)
          (%add-watch wd filename imask callback))))

    (define (%valid-watch-descriptor? wd)
      (and (pair? wd)
           (integer? (car wd))
           (integer? (cdr wd))
           (>= (car wd) 0)
           (>= (cdr wd) 0)))

    (define (inotify-rm-watch watch-descriptor)
      "Remove an existing WATCH-DESCRIPTOR."
      (if (not (%valid-watch-descriptor? watch-descriptor))
          (error "Invalid descriptor ~a" watch-descriptor)
          (begin
            (%remove-watch (car watch-descriptor) (cdr watch-descriptor))
            #t)))

    (define (inotify-valid-p watch-descriptor)
      "Check a watch specified by its WATCH-DESCRIPTOR."
      (if (not (%valid-watch-descriptor? watch-descriptor))
          #f
          (let ((entry (%find-descriptor (car watch-descriptor))))
            (and entry
                 (let loop ((ws (cdr entry)))
                   (cond ((null? ws) #f)
                         ((eqv? (caar ws) (cdr watch-descriptor)) #t)
                         (else (loop (cdr ws)))))))))

    ))
