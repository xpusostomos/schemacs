;; Tests for the fuller `(schemacs core tabulated-list)': the mode, the
;; buffer-local variables, sorting, tags and the entry accessors.
;;
;; Every expectation is GNU Emacs 31.1's layout for the same format and
;; entries (a terminal has no header line here, so the titles are the
;; buffer's first line - Emacs's own `tabulated-list-use-header-line'
;; nil layout).
;;--------------------------------------------------------------

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (schemacs core tabulated-list)
       tabulated-list-mode set!tabulated-list-format
       set!tabulated-list-entries set!tabulated-list-padding
       set!tabulated-list-sort-key tabulated-list-init-header
       tabulated-list-print tabulated-list-get-id tabulated-list-get-entry
       tabulated-list-put-tag tabulated-list-sort-key)
 (only (schemacs buffer)
       *current-buffer* get-buffer-create with-current-buffer current-buffer
       major-mode)
 (only (schemacs editfns)
       buffer-string goto-char point-min forward-line))

(define %buffer (get-buffer-create "*tabulated-list-test*"))

(define (with-list thunk)
  (parameterize ((*current-buffer* %buffer))
    (with-current-buffer %buffer
      (tabulated-list-mode)
      (set!tabulated-list-padding 2)
      (set!tabulated-list-format
       (vector (list "Name" 10 #t) (list "Size" 6 #t)))
      (set!tabulated-list-entries
       (list (cons 'b (vector "beta" "2"))
             (cons 'a (vector "alpha" "1"))))
      (set!tabulated-list-sort-key #f)
      (tabulated-list-init-header)
      (tabulated-list-print)
      (thunk))))

(test-begin "schemacs_core_tabulated_list")

(with-list
 (lambda ()
   (test-equal "the titles and rows are laid out in their columns"
     "  Name       Size\n  beta       2\n  alpha      1\n"
     (buffer-string))
   (test-equal "the mode is the list's"
     'tabulated-list-mode (major-mode))
   (goto-char (point-min))
   (forward-line 1)
   (test-equal "the first row's ID is its own" 'b (tabulated-list-get-id))
   (test-equal "and its entry is the column vector"
     '("beta" "2") (vector->list (tabulated-list-get-entry)))
   ;; The tuples are the dotted `(ID . [COLS])` form here.
   (test-equal "the entry's second column is read too"
     "2" (vector-ref (tabulated-list-get-entry) 1))
   ;; `(tabulated-list-print t)` leaves point on the entry it was on.
   (goto-char (point-min))
   (forward-line 1)
   (tabulated-list-print #t)
   (test-equal "remember-pos keeps point on its entry"
     'b (tabulated-list-get-id))))

;; `S' on the Name column: alpha sorts before beta.
(with-list
 (lambda ()
   (set!tabulated-list-sort-key (cons "Name" #f))
   (tabulated-list-print #t)
   (test-equal "sorting on Name puts alpha first"
     "  Name       Size\n  alpha      1\n  beta       2\n"
     (buffer-string))
   (test-equal "and the sort key says so"
     '("Name" . #f) (tabulated-list-sort-key))))

;; A tag replaces part of the padding area.
(with-list
 (lambda ()
   (goto-char (point-min))
   (forward-line 1)
   (tabulated-list-put-tag "*")
   (test-equal "put-tag writes in the padding"
     "  Name       Size\n* beta       2\n  alpha      1\n"
     (buffer-string))))

(test-end "schemacs_core_tabulated_list")
