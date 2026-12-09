;; Tests for `(schemacs bookmark)': the record accessors, setting and
;; jumping, the save/load round trip and the bookmark list.
;;
;; Every expectation was measured on Emacs 31.1 first (the record
;; shapes, the jump results, the list's entries). The saved file's
;; stamp names `utf-8-unix` here where Emacs writes `utf-8-emacs`: this
;; tree's coding layer has no `utf-8-emacs` (a named departure).
;;--------------------------------------------------------------
(import
 (scheme base)
 (only (guile) parameterize)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs buffer) allocate-buffer *current-buffer* current-buffer
       buffer-name buffer-file-name set-buffer with-current-buffer
       get-buffer get-buffer-create erase-buffer)
 (only (schemacs frame) new-frame *current-frame* *frame-list*
       *echo-area-buffer* frame-selected-window set-window-buffer!)
 (only (schemacs files) make-temp-file insert-file-contents find-file
       locate-user-emacs-file)
 (only (schemacs fileio) expand-file-name)
 (only (schemacs editfns) point point-min point-max goto-char
       buffer-substring-no-properties buffer-string insert
       line-end-position forward-line)
 (only (schemacs fns) string-search)
 (only (schemacs subr) with-temp-buffer string-prefix-p)
 (only (schemacs core tabulated-list) tabulated-list-entries)
 (only (schemacs bookmark)
       *bookmark-default-file* bookmark-alist bookmark-make-record-default
       bookmark-get-bookmark bookmark-get-filename bookmark-get-position
       bookmark-get-front-context-string bookmark-get-rear-context-string
       bookmark-get-last-modified bookmark-set-internal bookmark-jump
       bookmark-jump-other-window bookmark-rename bookmark-delete
       bookmark-delete-all bookmark-write-file bookmark-load bookmark-save
       bookmark-buffer-file-name bookmark-buffer-name bookmark-store
       bookmark-bmenu-list bookmark-bmenu-bookmark bookmark-bmenu-mark
       bookmark-bmenu-execute-deletions bookmark-bmenu-delete
       bookmark-bmenu--revert bookmark-time-to-save-p bookmark-location
       bookmark-maybe-sort-alist bookmark-get-annotation bookmark-set-annotation
       bookmark-name-from-full-record bookmark-all-names))

(define %dir (string-append (make-temp-file "bookmark-test" #t) "/"))
(define %file (string-append %dir "f.txt"))

(call-with-output-file %file
  (lambda (port)
    (display "0123456789abcdefghij0123456789\n" port)
    (display "ABCDEFGHIJKLMNOPQRST0123456789\n" port)))

(define %buffer (allocate-buffer))
(define %test-display (make <test-display>))
(define %frame (parameterize ((current-display %test-display))
                 (new-frame %buffer 24 80)))

(test-begin "schemacs_bookmark")

(parameterize ((current-display %test-display))
  (parameterize ((*current-frame* %frame) (*frame-list* (list %frame))
                 (*current-buffer* %buffer) (*echo-area-buffer* #f))
    (set-window-buffer! (frame-selected-window %frame) %buffer)
    (erase-buffer)

    ;;--------------------------------------------------------------
    ;; The record
    ;;--------------------------------------------------------------
    (find-file %file)
    ;; Point 9 is on the 'a' of "abcdefghij" (1-based), with plenty of
    ;; context either side.
    (goto-char 9)
    (bookmark-set-internal "Set bookmark named" "bm1" 'overwrite)

    (test-equal "the record's filename is the visited file"
      (expand-file-name %file)
      (expand-file-name (bookmark-get-filename "bm1")))

    (test-equal "the record's position is point"
      9
      (bookmark-get-position "bm1"))

    ;; Measured on Emacs 31.1 with the same fixture: point 9 leaves 16
    ;; characters after it, and not 16 before it.
    (test-equal "the record's contexts are `bookmark-search-size' characters"
      '("89abcdefghij0123" #f)
      (list (bookmark-get-front-context-string "bm1")
            (bookmark-get-rear-context-string "bm1")))

    (test-assert "the record has a last-modified time"
      (and (bookmark-get-last-modified "bm1") #t))

    (test-equal "the alist's first element is the new bookmark"
      "bm1"
      (bookmark-name-from-full-record (car bookmark-alist)))

    ;;--------------------------------------------------------------
    ;; Jumping
    ;;--------------------------------------------------------------
    (test-equal "jumping visits the file at the bookmarked position"
      (list (expand-file-name %file) 9)
      (let ((other (get-buffer-create "other")))
        (set-buffer other)
        (bookmark-jump "bm1")
        (list (expand-file-name (buffer-file-name)) (point))))

    ;; Context: insert a line above, so the stored position is wrong but
    ;; the stored context finds the place.
    (with-current-buffer (find-file %file)
      (goto-char (point-min))
      (insert "inserted line\n"))
    (test-equal "jumping uses the context when the position moved"
      "89abcdefghij0123456789"
      (let ((other (get-buffer-create "other2")))
        (set-buffer other)
        (bookmark-jump "bm1")
        (buffer-substring-no-properties (point) (line-end-position))))

    ;;--------------------------------------------------------------
    ;; Rename, delete
    ;;--------------------------------------------------------------
    (bookmark-rename "bm1" "bm2")
    (test-equal "rename changes the name"
      '("bm2")
      (bookmark-all-names))

    (bookmark-delete "bm2")
    (test-equal "delete leaves the alist empty"
      '()
      bookmark-alist)

    ;;--------------------------------------------------------------
    ;; Save and load
    ;;--------------------------------------------------------------
    (bookmark-set-internal "Set bookmark named" "bm3" 'overwrite)
    (bookmark-set-annotation "bm3" "note one")
    (bookmark-write-file (string-append %dir "bookmarks"))
    (test-assert "the saved file starts with the version stamp"
      (let ((text (with-temp-buffer
                    (insert-file-contents (string-append %dir "bookmarks"))
                    (buffer-string))))
        (string-prefix-p ";;;; Emacs Bookmark Format Version 1" text)))
    (test-equal "the saved file holds the bookmark and its annotation"
      #t
      (let ((text (with-temp-buffer
                    (insert-file-contents (string-append %dir "bookmarks"))
                    (buffer-string))))
        (and (string? text)
             (string-search "bm3" text)
             (string-search "note one" text)
             #t)))

    (set! bookmark-alist '())
    (bookmark-load (string-append %dir "bookmarks") #t #t)
    (test-equal "a load restores the name and annotation"
      '("bm3" "note one")
      (list (bookmark-name-from-full-record (car bookmark-alist))
            (bookmark-get-annotation "bm3")))

    ;;--------------------------------------------------------------
    ;; The list
    ;;--------------------------------------------------------------
    (bookmark-bmenu-list)
    (test-equal "the list's entry names the bookmark"
      '("bm3")
      (map (lambda (e) (vector-ref (cadr e) 1)) (tabulated-list-entries)))

    (let ((menu (get-buffer "*Bookmark List*")))
      (with-current-buffer menu
        (goto-char (point-min))
        ;; This tree has no header line, so the column titles are the
        ;; buffer's first line; the first entry is the next one.
        (forward-line 1)
        (test-equal "the bookmark at point is named"
          "bm3"
          (bookmark-bmenu-bookmark))
        (bookmark-bmenu-delete)
        (bookmark-bmenu-execute-deletions)))
    (test-equal "executing the deletions empties the alist"
      '()
      bookmark-alist)

    ;;--------------------------------------------------------------
    ;; Names
    ;;--------------------------------------------------------------
    (test-equal "a file buffer's bookmark name is the file's basename"
      "f.txt"
      (with-current-buffer (find-file %file)
        (bookmark-buffer-name)))

    (test-equal "the buffer's file name is the absolute name"
      (expand-file-name %file)
      (with-current-buffer (find-file %file)
        (bookmark-buffer-file-name)))))

(test-end "schemacs_bookmark")
