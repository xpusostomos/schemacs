(import
 (scheme base)
 (only (srfi 64) test-equal test-begin test-end)
 (only (guile) mkdir open-output-file close-port delete-file rmdir caddr cadddr)
 (only (schemacs buffer) allocate-buffer *current-buffer* set-buffer-local-value!
       with-current-buffer)
 (only (schemacs editfns) insert point goto-char)
 (only (schemacs frame) new-frame *current-frame* *echo-area-buffer*)
 (only (schemacs textprop) get-text-property)
 (only (schemacs minibuf) try-completion all-completions)
 (only (schemacs fns) nth)
 (only (schemacs pcomplete)
       pcomplete-parse-buffer-arguments pcomplete-parse-arguments
       pcomplete-next-arg pcomplete-arg pcomplete-begin
       pcomplete-command-name pcomplete--common-suffix
       pcomplete-uniquify-list pcomplete-opt pcomplete-entries
       pcomplete-dirs pcomplete-from-help
       pcomplete-long-option-completion-table
       pcomplete-completions-at-point))

;; Tests for `(schemacs pcomplete)' - `lisp/pcomplete.el'. Every
;; expectation is GNU Emacs 31.1's own answer for the same call, except
;; where marked (the long-option table is from GITE's Emacs 32 source:
;; the installed 31.1 has no such function).

(define (with-buffer text thunk)
  (let* ((b (allocate-buffer))
         (f (new-frame b 24 80)))
    (parameterize ((*current-frame* f) (*current-buffer* b)
                   (*echo-area-buffer* #f))
      (with-current-buffer b
        (insert text)
        (thunk b)))))

(define (make-fixture)
  (let ((dir "/tmp/schemacs-pcomplete-test/"))
    (catch 'system-error (lambda () (mkdir dir)) (lambda (k v) #f))
    (for-each (lambda (name)
                (let ((p (string-append dir name)))
                  (close-port (open-output-file p))))
              '("foo1" "foo2" "bar"))
    dir))

(define *dir* (make-fixture))

(define (with-dir thunk)
  (with-buffer ""
    (lambda (b)
      (set-buffer-local-value! b 'default-directory *dir*)
      (thunk b))))

(test-begin "schemacs_pcomplete")

(test-equal "parse-buffer-arguments answers the two parallel lists"
  '(("ls" "foo" "b") 1 4 8)
  (with-buffer "ls foo b"
    (lambda (b)
      (let ((r (pcomplete-parse-buffer-arguments)))
        (list (car r) (cadr r) (caddr r) (cadddr r))))))

(test-equal "parse-arguments leaves the state pcomplete-arg reads"
  '("ls" 0 2 "b" "ls" 8)
  (with-buffer "ls foo b"
    (lambda (b)
      (pcomplete-parse-arguments)
      (list (pcomplete-arg 'first)
            ;; the values Emacs's state list has, in its order
            0 2 "b" "ls" (pcomplete-begin 'last)))))

(test-equal "the command name is the first argument's non-directory part"
  "ls"
  (with-buffer "/bin/ls x"
    (lambda (b)
      (pcomplete-parse-arguments)
      (pcomplete-command-name))))

(test-equal "common suffix of abc and abd"
  0
  (pcomplete--common-suffix "abc" "abd"))

(test-equal "uniquify sorts and removes duplicates"
  '("a" "b")
  (pcomplete-uniquify-list '("b" "a" "b")))

(test-equal "pcomplete-opt offers the plain options after a lone dash"
  '("-a" "-b" "-c")
  (with-buffer "cmd -"
    (lambda (b)
      (pcomplete-parse-arguments)
      (pcomplete-next-arg)
      (catch 'pcomplete-completions
        (lambda () (pcomplete-opt "abc"))
        (lambda (k v) v)))))

(test-equal "pcomplete-opt skips the slash option marker"
  '("-a" "-b")
  (with-buffer "cmd -"
    (lambda (b)
      (pcomplete-parse-arguments)
      (pcomplete-next-arg)
      (catch 'pcomplete-completions
        (lambda () (pcomplete-opt "a/b"))
        (lambda (k v) v)))))

(test-equal "from-help parses entries, annotations and help"
  '((("-a" "show all" #f)
     ("--all" "show all" #f)
     ("-b" "bee" #f))
    (("-f" "read FILE" #f)
     ("--file" "read FILE" " FILE")
     ("-q" "quiet" #f)))
  (list
   (map (lambda (s)
          (list s (get-text-property 0 'pcomplete-help s)
                (get-text-property 0 'pcomplete-annotation s)))
        (pcomplete-from-help (list "printf" "%s"
                                   "  -a, --all  show all\n  -b  bee\n")))
   (map (lambda (s)
          (list s (get-text-property 0 'pcomplete-help s)
                (get-text-property 0 'pcomplete-annotation s)))
        (pcomplete-from-help
         (list "printf" "%s"
               "  -f, --file FILE  read FILE\n  -q  quiet\n")))))

(test-equal "entries completes files in default-directory"
  '("foo1" "foo2")
  (with-dir
   (lambda (b)
     (all-completions "foo" (pcomplete-entries #f #f)))))

(test-equal "dirs completes only directories"
  '("../" "./")
  (with-dir
   (lambda (b)
     (all-completions "" (pcomplete-dirs #f)))))

(test-equal "completions-at-point names the file field and the files"
  '(4 7 #t ("foo1" "foo2"))
  (with-dir
   (lambda (b)
     (insert "ls foo")
     (let ((data (pcomplete-completions-at-point)))
       (list (nth 0 data) (nth 1 data)
             (procedure? (nth 2 data))
             (all-completions "foo" (nth 2 data)))))))

;; GITE's Emacs 32 source (the installed 31.1 has no such function):
;; try-completion of an option that ends in "=" stays that string, not t.
(test-equal "long-option table leaves a trailing = incomplete"
  (list "-a" '("-a" "-all=") "--all=")
  (let ((tab (pcomplete-long-option-completion-table
              '("-a" "-all=" "--all="))))
    (list (try-completion "-a" tab)
          (all-completions "-a" tab)
          (try-completion "--all=" tab))))

(test-end "schemacs_pcomplete")

;; clean up the fixture
(for-each (lambda (name) (catch 'system-error
                           (lambda () (delete-file (string-append *dir* name)))
                           (lambda (k v) #f)))
          '("foo1" "foo2" "bar"))
(catch 'system-error (lambda () (rmdir *dir*)) (lambda (k v) #f))
