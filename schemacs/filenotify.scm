;;; filenotify.scm --- File notification abstraction -*- scheme -*-
;;
;; A port of GNU Emacs's `lisp/filenotify.el' over the inotify backend
;; in `(schemacs inotify)'. The library variable `file-notify--library'
;; is 'inotify (the backend is built in), matching a GNU/Linux Emacs.
;;
;; **Named departure**: there is no `file-notify-error' condition type
;; here - this tree has no `define-error' - so a file-notification
;; failure is an `error' with the C's message. Autorevert wraps the
;; watch call in `ignore-errors', which is the only caller that
;; matters.
;;--------------------------------------------------------------

(define-library (schemacs filenotify)
  (import
    (scheme base)
    (only (guile) while caddr)
    (only (schemacs inotify)
          inotify-add-watch inotify-rm-watch inotify-valid-p)
    (only (schemacs command) define-command)
    (only (schemacs editfns) message)
    (only (schemacs subr) delq)
    (only (schemacs fns)
          string-equal make-hash-table puthash gethash remhash maphash
          concat)
    (only (schemacs core cl-seq) clrhash)
    (only (schemacs fileio)
          expand-file-name directory-file-name file-name-absolute-p
          file-name-nondirectory file-name-directory
          file-directory-p find-file-name-handler)
    (only (schemacs xdisp) file-remote-p)
    (only (schemacs files)
          file-local-name file-name-unquote backup-file-name-p)
    (only (schemacs keymap) *special-event-map* define-key)
    (only (schemacs core timer) run-at-time))

  (export file-notify--library file-notify-descriptors
          file-notify--watch file-notify--watch-make
          file-notify--watch-directory file-notify--watch-filename
          file-notify--watch-callback set!file-notify--watch-callback
          file-notify--watch-absolute-filename
          file-notify-p file-notify--event file-notify--callback
          make-file-notify
          file-notify--rename file-notify--rename-make
          file-notify--rename-watch file-notify--rename-desc
          file-notify--rename-from-file file-notify--rename-cookie
          file-notify--pending-rename set!file-notify--pending-rename
          file-notify-handle-event file-notify--callback-inotify
          file-notify-callback file-notify-add-watch file-notify-rm-watch
          file-notify-rm-all-watches file-notify-valid-p)

  (begin

    (define file-notify-debug #f)
    (define file-notify--library 'inotify)

    (define-record-type <file-notify--watch>
      (file-notify--watch-make directory filename callback)
      file-notify--watch?
      (directory file-notify--watch-directory)
      (filename file-notify--watch-filename)
      (callback file-notify--watch-callback set!file-notify--watch-callback))

    (define (file-notify--watch-absolute-filename watch)
      "Return the absolute filename observed by WATCH."
      (if (file-notify--watch-filename watch)
          (expand-file-name (file-notify--watch-filename watch)
                            (file-notify--watch-directory watch))
          (file-notify--watch-directory watch)))

    (define file-notify-descriptors
      (make-hash-table ':test 'equal))

    ;; The event object: Emacs's `(file-notify :event E :callback C)'.
    ;; Emacs also makes a list-shaped `(file-notify E C)' (the named
    ;; list struct); accept both here.
    (define-record-type <file-notify>
      (%make-file-notify event callback)
      file-notify-record?
      (event %file-notify-event)
      (callback %file-notify-callback))

    (define (file-notify-p object)
      (or (file-notify-record? object)
          (and (pair? object)
               (eq? (car object) 'file-notify)
               (pair? (cdr object))
               (pair? (cddr object)))))

    (define (file-notify--event object)
      (if (file-notify-record? object)
          (%file-notify-event object)
          (cadr object)))

    (define (file-notify--callback object)
      (if (file-notify-record? object)
          (%file-notify-callback object)
          (caddr object)))

    (define (make-file-notify . args)
      ;; `(make-file-notify :-event E :-callback C)'.
      (let loop ((rest args) (event #f) (callback #f))
        (cond ((null? rest)
               (%make-file-notify event callback))
              ((eq? (car rest) ':-event)
               (loop (cddr rest) (cadr rest) callback))
              ((eq? (car rest) ':-callback)
               (loop (cddr rest) event (cadr rest)))
              (else (loop (cddr rest) event callback)))))

    (define (file-notify-handle-event object)
      "Handle a file system monitoring event, coming from backends."
      (when file-notify-debug
        (message "file-notify-handle-event ~a" object))
      (if (file-notify-p object)
          ;; GNU Emacs's `(apply (file-notify--callback object)
          ;; (file-notify--event object))': the event's fields are the
          ;; callback's arguments, and each backend answers one *list*.
          (apply (file-notify--callback object) (file-notify--event object))
          (error "Not a valid file-notify-event ~a" object)))

    (define-key *special-event-map* (vector 'file-notify)
      file-notify-handle-event)

    (define-record-type <file-notify--rename>
      (file-notify--rename-make watch desc from-file cookie)
      file-notify--rename?
      (watch file-notify--rename-watch)
      (desc file-notify--rename-desc)
      (from-file file-notify--rename-from-file)
      (cookie file-notify--rename-cookie))

    (define file-notify--pending-rename #f)

    (define (file-notify--expand-file-name watch file)
      "Full file name of FILE reported for WATCH."
      (directory-file-name
       (if (file-name-absolute-p file)
           (concat (file-remote-p (file-notify--watch-directory watch))
                   (file-local-name file))
           (expand-file-name file (file-notify--watch-directory watch)))))

    (define (file-notify--callback-inotify desc actions file . rest)
      "Notification callback for inotify."
      (let ((file1-or-cookie (and (pair? rest) (car rest))))
        (file-notify--handle-event
         desc
         (delq #f
               (map (lambda (action)
                      (cond ((eq? action 'create) 'created)
                            ((eq? action 'modify) 'changed)
                            ((eq? action 'attrib) 'attribute-changed)
                            ((memq action '(delete delete-self move-self))
                             'deleted)
                            ((eq? action 'moved-from) 'renamed-from)
                            ((eq? action 'moved-to) 'renamed-to)
                            ((memq action '(stopped ignored unmount)) 'stopped)
                            (else #f)))
                    actions))
         file file1-or-cookie)))

    (define (file-notify-callback desc actions file . rest)
      "Notification callback for file name handlers."
      (let ((file1-or-cookie (and (pair? rest) (car rest))))
        (file-notify--handle-event
         desc
         (delq #f
               (map (lambda (action)
                      (cond
                       ((eq? action 'stopped) 'stopped)
                       ((memq action '(created changed attribute-changed
                                       deleted))
                        action)
                       ((eq? action 'moved) 'renamed)
                       ((eq? action 'unmounted) 'stopped)
                       ((eq? action 'create) 'created)
                       ((eq? action 'modify) 'changed)
                       ((eq? action 'attrib) 'attribute-changed)
                       ((memq action '(delete delete-self move-self))
                        'deleted)
                       ((eq? action 'moved-from) 'renamed-from)
                       ((eq? action 'moved-to) 'renamed-to)
                       ((memq action '(ignored unmount)) 'stopped)
                       ((eq? action 'added) 'created)
                       ((eq? action 'modified) 'changed)
                       ((eq? action 'removed) 'deleted)
                       ((memq action '(renamed-from renamed-to)) action)
                       (else #f)))
                    (if (pair? actions) actions (list actions))))
         file file1-or-cookie)))

    (define (file-notify--call-handler watch desc action file file1)
      "Call the handler of WATCH with the arguments DESC, ACTION, FILE and FILE1."
      (when (or (eq? action 'stopped)
                (not (file-notify--watch-filename watch))
                (null? (file-notify--watch-filename watch))
                (string-equal (file-notify--watch-filename watch)
                              (file-name-nondirectory file))
                (and (string? file1)
                     (string-equal (file-notify--watch-filename watch)
                                   (file-name-nondirectory file1))))
        (when (file-notify--watch-callback watch)
          (when file-notify-debug
            (message "file-notify--call-handler ~a ~a ~a ~a"
                     desc action file file1))
          ((file-notify--watch-callback watch)
           (if file1
               (list desc action file file1)
               (list desc action file))))))

    (define (file-notify--check-pending-rename)
      "Fire a `deleted' event from a pending `rename'."
      (when file-notify--pending-rename
        (file-notify--call-handler
         (file-notify--rename-watch file-notify--pending-rename)
         (file-notify--rename-desc file-notify--pending-rename)
         'deleted
         (file-notify--rename-from-file file-notify--pending-rename)
         (begin
           (set! file-notify--pending-rename #f)
           #f))))

    (define (file-notify--handle-event desc actions file file1-or-cookie)
      "Handle an event returned from file notification."
      (let ((watch (gethash desc file-notify-descriptors)))
        (when watch
          (let ((file (file-notify--expand-file-name watch file)))
            (when file
              (while (pair? actions)
                (let* ((action (car actions))
                       (file1 #f))
                  (set! actions (cdr actions))
                  (when watch
                    (when file-notify--pending-rename
                      (unless (and (equal? (file-notify--rename-cookie
                                            file-notify--pending-rename)
                                           file1-or-cookie)
                                   (eq? action 'renamed-to))
                        (file-notify--call-handler
                         (file-notify--rename-watch
                          file-notify--pending-rename)
                         (file-notify--rename-desc
                          file-notify--pending-rename)
                         'deleted
                         (file-notify--rename-from-file
                          file-notify--pending-rename)
                         #f)
                        (set! file-notify--pending-rename #f)))

                    (cond
                     ((eq? action 'renamed)
                      (if file1-or-cookie
                          (set! file1
                                (file-notify--expand-file-name
                                 watch file1-or-cookie))
                          (set! action 'deleted)))
                     ((eq? action 'renamed-from)
                      (set! file-notify--pending-rename
                            (file-notify--rename-make watch desc file
                                                      file1-or-cookie))
                      (set! action #f)
                      (run-at-time 0.1 #f file-notify--check-pending-rename))
                     ((eq? action 'renamed-to)
                      (if file-notify--pending-rename
                          (let ((pending-watch
                                 (file-notify--rename-watch
                                  file-notify--pending-rename))
                                (pending-desc
                                 (file-notify--rename-desc
                                  file-notify--pending-rename))
                                (from-file
                                 (file-notify--rename-from-file
                                  file-notify--pending-rename)))
                            (set! file1 file)
                            (set! file from-file)
                            (unless (equal? desc pending-desc)
                              (file-notify--call-handler
                               pending-watch pending-desc 'renamed
                               file file1))
                            (set! file-notify--pending-rename #f)
                            (set! action 'renamed))
                          (set! action 'created))))

                    (when action
                      (file-notify--call-handler watch desc action file file1)))

                  ;; Stop handling.
                  (when (or (eq? action 'stopped)
                            (and watch
                                 (memq action '(deleted renamed))
                                 (not (and (string? file1)
                                           (backup-file-name-p file1)))
                                 (string-equal
                                  file
                                  (file-notify--watch-absolute-filename
                                   watch))))
                    (file-notify--check-pending-rename)
                    (set! actions '())
                    (when (eq? action 'stopped)
                      (set!file-notify--watch-callback watch #f))
                    (file-notify-rm-watch desc)))))))))

    ;;----------------------------------------------------------------
    ;; The backend dispatch - `file-notify--add-watch-inotify'
    ;;----------------------------------------------------------------

    (define (file-notify--add-watch-inotify dir flags)
      "Add a watch for DIR with FLAGS, using inotify."
      (inotify-add-watch
       dir
       ;; Elisp's `append' ignores nil; Scheme's requires a list, so
       ;; each `and' is an `if' with the empty list for its absent arm.
       (append
        '(dont-follow ignored unmount)
        (if (memq 'change flags)
            '(create delete delete-self modify move-self move)
            '())
        (if (memq 'attribute-change flags)
            '(attrib)
            '()))
       file-notify--callback-inotify))

    (define (file-notify-add-watch file flags callback)
      "Add a watch for filesystem events pertaining to FILE."
      ;; Check arguments. Emacs signals `wrong-type-argument' and
      ;; `file-notify-error'; this tree has neither condition type (see
      ;; the header) and signals `error' with the C's message.
      (unless (string? file)
        (error "Wrong type argument: stringp, ~a" file))
      (set! file (expand-file-name file))
      (unless (list? flags)
        (error "Wrong type argument: listp, ~a" flags))
      (unless (procedure? callback)
        (error "Wrong type argument: functionp, ~a" callback))
      (let* ((handler (find-file-name-handler file 'file-notify-add-watch))
             (dir (directory-file-name
                   (if (file-directory-p file)
                       file
                       (file-name-directory file)))))
        (unless (file-directory-p dir)
          (error "Directory does not exist ~a" dir))
        (let ((desc
               (if handler
                   (handler 'file-notify-add-watch dir flags callback)
                   (file-notify--add-watch-inotify dir flags))))
          ;; Modify `file-notify-descriptors'.
          (let ((watch (file-notify--watch-make
                        ;; We do not want to enter quoted file names
                        ;; into the hash.
                        (file-name-unquote dir)
                        (if (file-directory-p file)
                            #f
                            (file-name-nondirectory file))
                        callback)))
            (puthash desc watch file-notify-descriptors))
          ;; Return descriptor.
          (when file-notify-debug
            (message "file-notify-add-watch ~a ~a" desc file))
          desc)))

    (define (file-notify-rm-watch descriptor)
      "Remove an existing watch specified by its DESCRIPTOR."
      (let ((watch (gethash descriptor file-notify-descriptors)))
        (when watch
          ;; If we are called from a `stopped' event, do nothing.
          (when (file-notify--watch-callback watch)
            (when file-notify-debug
              (message "file-notify-rm-watch ~a" descriptor))
            (let ((handler (find-file-name-handler
                            (file-notify--watch-directory watch)
                            'file-notify-rm-watch)))
              (guard (e (#t #f))
                (if handler
                    (handler 'file-notify-rm-watch descriptor)
                    (inotify-rm-watch descriptor))))
            ;; Send a `stopped' event, then make sure this is the last
            ;; time the callback was invoked.
            ;; The C's `(unwind-protect (file-notify-handle-event ...)
            ;; (setf ... nil))': the callback is cleared even when the
            ;; event cannot be delivered.
            (dynamic-wind
              (lambda () #f)
              (lambda ()
                (guard (e (#t #f))
                  (file-notify-handle-event
                   (make-file-notify ':-event
                                     (list descriptor 'stopped
                                           (file-notify--watch-absolute-filename
                                            watch))
                                     ':-callback file-notify-callback))))
              (lambda ()
                (set!file-notify--watch-callback watch #f))))
          ;; Remove descriptor.
          (remhash descriptor file-notify-descriptors))))

    (define-command (file-notify-rm-all-watches)
      "Remove all existing file notification watches from Emacs."
      (interactive)
      (maphash (lambda (key value) (file-notify-rm-watch key))
               file-notify-descriptors)
      (clrhash file-notify-descriptors))

    (define (file-notify-valid-p descriptor)
      "Check a watch specified by its DESCRIPTOR."
      (let ((watch (gethash descriptor file-notify-descriptors)))
        (if watch
            (let ((handler (find-file-name-handler
                            (file-notify--watch-directory watch)
                            'file-notify-valid-p)))
              (and (if handler
                       (handler 'file-notify-valid-p descriptor)
                       (inotify-valid-p descriptor))
                   #t))
            #f)))

    ))
