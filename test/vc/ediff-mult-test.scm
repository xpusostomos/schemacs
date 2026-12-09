;; Tests for `(schemacs vc ediff-mult)': the meta-list API, the
;; directory intersection, the session group buffer (its text, overlays,
;; read-only state and navigation) and the marking of sessions.
;;
;; Every expectation was measured on Emacs 31.1 with `(require 'ediff)'
;; in `emacs -Q --batch' first, on the same fixture files (whose times
;; are pinned so the listing's date column is deterministic).
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs vc ediff-mult)
       ediff-make-new-meta-list-element ediff-make-new-meta-list-header
       ediff-get-session-objA-name ediff-get-session-objB-name
       ediff-get-session-objC-name ediff-get-session-activity-marker
       ediff-get-session-status ediff-meta-session-p
       ediff-intersect-directories ediff-add-slash-if-directory
       ediff-fill-leading-zero ediff-format-date ediff-membership-code1
       ediff-membership-code2 ediff-membership-code3
       ediff-prepare-meta-buffer ediff-redraw-directory-group-buffer
       ediff-next-meta-item ediff-get-meta-info ediff-mark-session-for-hiding
       ediff-mark-session-for-operation ediff-update-meta-buffer
       ediff-meta-list ediff-meta-buffer ediff-registry-buffer
       ediff-meta-action-function ediff-meta-redraw-function
       ediff-metajob-name ediff-hide-marked-sessions ediff-unmark-all-for-hiding
       ediff-get-group-objA ediff-get-group-objB ediff-get-group-objC
       ediff-get-group-comparison-func
       ediff-setup-meta-map ediff-meta-mode)
 (only (schemacs vc ediff-diff) *ediff-unique-buffer-name-function*)
 (only (schemacs vc ediff-init) ediff-buffer-live-p)
 (only (schemacs buffer) allocate-buffer get-buffer-create current-buffer
       *current-buffer* buffer-name buffer-file-name erase-buffer
       buffer-read-only? buffer-modified-p overlays-in make-overlay
       overlay-put overlay-get)
 (only (schemacs editfns) insert buffer-string point point-min point-max
       goto-char)
 (only (schemacs search) search-forward)
 (only (schemacs fileio) file-directory-p file-exists-p set-file-times)
 (only (schemacs files) make-directory with-temp-file kill-buffer)
 (only (schemacs timefns) decode-time)
 (only (schemacs data) mod)
 (only (schemacs fns) nth concat %length sort)
 (only (schemacs dispnew) current-display)
 (only (schemacs test-display) <test-display>)
 (only (schemacs frame) new-frame *current-frame*)
 (only (oop goops) make))

(test-begin "schemacs_vc_ediff_mult")

;;----------------------------------------------------------------
;; The fixture: two directories whose files have pinned times
;;----------------------------------------------------------------
(define %d1 "/tmp/schemacs-ediff-mult/d1/")
(define %d2 "/tmp/schemacs-ediff-mult/d2/")

(define (write-fixture path text)
  (with-temp-file path (insert text)))

(define (make-fixture!)
  (make-directory "/tmp/schemacs-ediff-mult" #t)
  (make-directory %d1 #t)
  (make-directory %d2 #t)
  (make-directory (string-append %d1 "sub") #t)
  (write-fixture (string-append %d1 "a.txt") "a\n")
  (write-fixture (string-append %d1 "b.txt") "b\n")
  (write-fixture (string-append %d2 "b.txt") "b\n")
  (write-fixture (string-append %d2 "c.txt") "c\n")
  (for-each (lambda (p) (set-file-times p 1791213600))
            (list (string-append %d1 "a.txt")
                  (string-append %d1 "b.txt")
                  (string-append %d2 "b.txt")
                  (string-append %d2 "c.txt"))))

(make-fixture!)

;; The editor harness: `meta-insert-file-info1' asks the selected
;; window its width, as Emacs's does.
(define %display (make <test-display>))
(current-display %display)
(define %frame (new-frame (get-buffer-create "ediff-mult-test") 24 80))

;; `ediff-unique-buffer-name' is ediff-util's (above this library);
;; its seam is stubbed with the `(concat BASE SUFFIX)' Emacs's does.
(*ediff-unique-buffer-name-function*
 (lambda (base suffix) (concat base suffix)))

;;----------------------------------------------------------------
;; The meta-list API (measured shapes)
;;----------------------------------------------------------------
(test-equal "a new meta-list element is the C's five slots"
  '(#f #f ("a" #f) ("b" #f) (#f #f))
  (ediff-make-new-meta-list-element "a" "b" #f))

(test-equal "the header carries regexp, three objects, save dir and comparator"
  '("rx" "A" "B" "C" "save" #t)
  (let ((h (ediff-make-new-meta-list-header "rx" "A" "B" "C" "save" string=?)))
    (list (nth 0 h) (nth 1 h) (nth 2 h) (nth 3 h) (nth 4 h)
          (procedure? (nth 5 h)))))

(test-equal "the activity marker is nil, + or -"
  (list #f (char->integer #\-) (char->integer #\+))
  (parameterize ((*current-buffer* (allocate-buffer)))
    (let* ((virgin (ediff-make-new-meta-list-element "a" "b" #f))
           (dead-buf (get-buffer-create "ediff-mult-dead"))
           (live-buf (get-buffer-create "ediff-mult-live"))
           (dead (list dead-buf #f (list "a" #f) (list "b" #f) (list #f #f)))
           (live (list live-buf #f (list "a" #f) (list "b" #f) (list #f #f))))
      (kill-buffer dead-buf)
      (list (ediff-get-session-activity-marker virgin)
            (ediff-get-session-activity-marker dead)
            (ediff-get-session-activity-marker live)))))

(test-equal "a session of two directories is a meta session; files are not"
  '(#t #f)
  (list
   (ediff-meta-session-p
    (ediff-make-new-meta-list-element %d1 %d2 #f))
   (ediff-meta-session-p
    (ediff-make-new-meta-list-element (concat %d1 "a.txt")
                                      (concat %d2 "b.txt") #f))))

(test-equal "a directory name gets a trailing slash" '("sub/" "b.txt")
  (list (ediff-add-slash-if-directory %d1 "sub")
        (ediff-add-slash-if-directory %d1 "b.txt")))

(test-equal "leading zeroes pad to two" '("05" "12")
  (list (ediff-fill-leading-zero 5) (ediff-fill-leading-zero 12)))

(test-equal "a decoded time formats as the C's date string"
  "Jan  1 1970 00:00:00"
  (ediff-format-date (decode-time 0 #t)))

;;----------------------------------------------------------------
;; `ediff-intersect-directories' (measured on the fixture)
;;----------------------------------------------------------------
(define %intersection
  (lambda ()
    (ediff-intersect-directories 'ediff-files #f %d1 %d2)))

(test-equal "the common part is the files in both directories"
  (list (cons (concat %d1 "b.txt") (concat %d2 "b.txt")))
  (map (lambda (e)
         (cons (ediff-get-session-objA-name e)
               (ediff-get-session-objB-name e)))
       (cdr (car (%intersection)))))

(test-equal "the header keeps the directories and a comparator procedure"
  (list %d1 %d2 #f #f #t)
  ;; The group buffer is prepended to the header by
  ;; `ediff-prepare-meta-buffer', which shifts every accessor by one;
  ;; the test prepends a placeholder the same way.
  (let* ((h (car (car (%intersection))))
         (meta (list (cons #f h))))
    (list (ediff-get-group-objA meta) (ediff-get-group-objB meta)
          (ediff-get-group-objC meta)
          (nth 5 meta)
          (procedure? (ediff-get-group-comparison-func meta)))))

(test-equal "the difference list encodes the membership codes"
  '(("a.txt" . 2) ("c.txt" . 3) ("sub/" . 2))
  (cdr (cdr (%intersection))))

;;----------------------------------------------------------------
;; The session group buffer (measured text, and its state)
;;----------------------------------------------------------------
(define (%prepare!)
  (let* ((list (cons (ediff-make-new-meta-list-header
                      #f %d1 %d2 #f #f string=?)
                     (list (ediff-make-new-meta-list-element
                            (concat %d1 "a.txt") (concat %d2 "a.txt") #f)
                           (ediff-make-new-meta-list-element
                            (concat %d1 "b.txt") (concat %d2 "b.txt") #f))))
         (buf (parameterize ((*current-frame* %frame))
                (ediff-prepare-meta-buffer
                 (lambda args #f) list "*Test Group*"
                 ediff-redraw-directory-group-buffer 'ediff-files))))
    buf))

(define %buf (%prepare!))

(test-equal "the group buffer's text is the C's, line for line"
  (string-append
   "Ediff Session Group Panel: Compare two files\n\n"
   "     Type ? to show useful commands in this buffer\n\n"
   "\n"
   "*** Directory A: /tmp/schemacs-ediff-mult/d1/\n"
   "*** Directory B: /tmp/schemacs-ediff-mult/d2/\n"
   "\n"
   "\n"
   "\n"
   "        Size   Last modified           Name\n"
   "    ----------------------------------------------\n\n"
   "    Session 1:\n"
   "            2   Oct  5 2026 22:20:00   /tmp/schemacs-ediff-mult/d1/a.txt\n"
   "           --   *file doesn't exist*   /tmp/schemacs-ediff-mult/d2/a.txt\n"
   "    Session 2:\n"
   "            2   Oct  5 2026 22:20:00   /tmp/schemacs-ediff-mult/d1/b.txt\n"
   "            2   Oct  5 2026 22:20:00   /tmp/schemacs-ediff-mult/d2/b.txt\n")
  (parameterize ((*current-buffer* %buf) (*current-frame* %frame))
    (buffer-string)))

(test-equal "the buffer is read-only, unmodified, and has one overlay per session"
  '(#t #f 2)
  (parameterize ((*current-buffer* %buf) (*current-frame* %frame))
    (list (buffer-read-only? %buf) (buffer-modified-p)
          (length (overlays-in 1 (point-max))))))

(test-equal "the meta buffer and the meta list point at each other"
  (list #t #t)
  (parameterize ((*current-buffer* %buf) (*current-frame* %frame))
    (list (eq? (ediff-meta-buffer) %buf)
          (eq? (car (car (ediff-meta-list))) %buf))))

(test-equal "the action and redraw functions are the ones given"
  (list #t #t)
  (parameterize ((*current-buffer* %buf) (*current-frame* %frame))
    (list (procedure? (ediff-meta-action-function))
          (eq? (ediff-meta-redraw-function)
               ediff-redraw-directory-group-buffer))))

;;----------------------------------------------------------------
;; Navigation and marking (measured positions and statuses)
;;----------------------------------------------------------------
(test-equal "the first record's overlay starts at position 260"
  294
  (parameterize ((*current-buffer* %buf) (*current-frame* %frame))
    (goto-char (point-min))
    (ediff-next-meta-item 1)
    (point)))

(test-equal "the next record is found, and it is a session record"
  (list 455 #t)
  (parameterize ((*current-buffer* %buf) (*current-frame* %frame))
    (goto-char (point-min))
    (ediff-next-meta-item 1)
    (ediff-next-meta-item 1)
    (list (point)
          (and (ediff-get-meta-info (current-buffer) (point) 'noerror) #t))))

(test-equal "marking a session for hiding sets ?H and the redraw shows it"
  (list (char->integer #\H) #t)
  (parameterize ((*current-buffer* %buf) (*current-frame* %frame))
    (goto-char (point-min))
    (ediff-next-meta-item 1)
    (let ((info (ediff-get-meta-info (current-buffer) (point))))
      (ediff-mark-session-for-hiding info 'mark)
      (let ((status (ediff-get-session-status info)))
        (ediff-update-meta-buffer (current-buffer))
        (goto-char (point-min))
        (list status
              (and (search-forward " H  Session 1:" #f #t) #t))))))

(test-equal "marking a session for operation sets ?*"
  (char->integer #\*)
  (parameterize ((*current-buffer* %buf) (*current-frame* %frame))
    (goto-char (point-min))
    (ediff-next-meta-item 1)
    (let ((info (ediff-get-meta-info (current-buffer) (point))))
      (ediff-mark-session-for-operation info 'mark)
      (ediff-get-session-status info))))

(test-equal "unmarking clears the status"
  #f
  (parameterize ((*current-buffer* %buf) (*current-frame* %frame))
    (goto-char (point-min))
    (ediff-next-meta-item 1)
    (let ((info (ediff-get-meta-info (current-buffer) (point))))
      (ediff-mark-session-for-operation info 'unmark)
      (ediff-get-session-status info))))

(test-equal "hiding a marked session marks it ?I and the listing drops it"
  (list (char->integer #\I) #f)
  (parameterize ((*current-buffer* %buf) (*current-frame* %frame))
    (goto-char (point-min))
    (ediff-next-meta-item 1)
    (let ((info (ediff-get-meta-info (current-buffer) (point))))
      (ediff-mark-session-for-hiding info 'mark)
      (ediff-hide-marked-sessions #f)
      (goto-char (point-min))
      (list (ediff-get-session-status info)
            (search-forward "Session 1" #f #t)))))

(test-end "schemacs_vc_ediff_mult")
