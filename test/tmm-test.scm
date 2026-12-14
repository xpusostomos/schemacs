(import
 (scheme base)
 (only (srfi 64) test-equal test-assert test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display> set!test-display-script)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame) new-frame *current-frame* *echo-area-buffer*
       *default-frame-alist* frame-selected-window set-window-buffer! *frame-list*)
 (only (schemacs buffer) allocate-buffer *current-buffer* current-buffer
       with-current-buffer current-local-map get-buffer-create erase-buffer)
 (only (schemacs keymap) make-sparse-keymap define-key *default-keymap* lookup-key)
 (only (schemacs character) kbd)
 (only (schemacs command) define-command)
 (only (schemacs editfns) propertize buffer-string insert)
 (only (schemacs textprop) get-text-property put-text-property text-properties-at)
 (only (schemacs fns) concat)
 (only (schemacs xdisp) get-display-property)
 (only (schemacs menu-bar) menu-bar-item-at-x)
 (only (schemacs tmm)
       tmm-add-shortcuts tmm-get-keymap tmm-prompt tmm-define-keys
       tmm-shortcut tmm--shorten-space-width
       *tmm-mid-prompt* *tmm-shortcut-style* *tmm-shortcut-words*
       *tmm-short-cuts* *tmm-shortcut-inside-entry*
       *tmm-km-list* *tmm-table-undef* *tmm-c-prompt*
       *tmm-completion-prompt* tmm--completion-setup-hook))

;; Tests for `(schemacs tmm)' - `lisp/tmm.el'. Expectations are GNU
;; Emacs 31.1's own on the same inputs, measured with `emacs -Q --batch'.

(define result #f)

(define-command (tmm-test-foo) "Test command." (interactive)
  (set! result 'foo-ran) 'foo-value)
(define-command (tmm-test-bar) "Bar command." (interactive)
  (set! result 'bar-ran) 'bar-value)

(define *test-display* (make <test-display>))
(current-display *test-display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define ed (allocate-buffer))
(define frame (new-frame ed 24 80))

(define (with-test-buffer thunk)
  (parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
                 (*frame-list* (list frame)) (*current-buffer* ed))
    (set-window-buffer! (frame-selected-window frame) ed)
    (thunk)))

(test-begin "schemacs_tmm")

(test-equal "menu-bar-item-at-x finds the item under the pointer"
  '((file . 0) (options . 10))
  (with-test-buffer
    (lambda ()
      (list (menu-bar-item-at-x 0) (menu-bar-item-at-x 10)))))

(test-equal "tmm-add-shortcuts adds downcase/upcase shortcuts"
  '("b==>beta" "a==>alpha")
  (parameterize ((*tmm-short-cuts* '()) (*tmm-mid-prompt* "==>")
                 (*tmm-shortcut-style* '(downcase upcase))
                 (*tmm-shortcut-words* 2))
    (map car (tmm-add-shortcuts
              (list (cons "alpha" (cons 'a tmm-test-foo))
                    (cons "beta" (cons 'b (lambda () 2))))))))

(test-equal "tmm-add-shortcuts honours the style and words options"
  '(("E=>Edit" "F=>File")
    (" ----" "o=>Open" "s=>Save File"))
  (list
   (parameterize ((*tmm-short-cuts* '()) (*tmm-mid-prompt* "=>")
                  (*tmm-shortcut-style* 'upcase) (*tmm-shortcut-words* 2))
     (map car (tmm-add-shortcuts
               (list (cons "File" (cons 'f tmm-test-foo))
                     (cons "Edit" (cons 'e tmm-test-foo))))))
   (parameterize ((*tmm-short-cuts* '()) (*tmm-mid-prompt* "=>")
                  (*tmm-shortcut-style* 'downcase) (*tmm-shortcut-words* 2))
     (map car (tmm-add-shortcuts
               (list (cons "Save File" (cons 'a tmm-test-foo))
                     (cons "Open" (cons 'b tmm-test-foo))
                     (cons "--" (cons 'c 'ignore))))))))

(test-equal "tmm-add-shortcuts highlight inside the entry"
  '(("open" highlight) ("save File" highlight))
  (parameterize ((*tmm-short-cuts* '()) (*tmm-mid-prompt* "=>")
                 (*tmm-shortcut-style* 'downcase) (*tmm-shortcut-words* 2)
                 (*tmm-shortcut-inside-entry* #t))
    (map (lambda (x) (list (car x) (get-text-property 0 'face (car x))))
         (tmm-add-shortcuts
          (list (cons "Save File" (cons 'a tmm-test-foo))
                (cons "Open" (cons 'b tmm-test-foo)))))))

(test-equal "tmm-add-shortcuts avoids duplicate shortcut characters"
  '("a=>Alpha" "A=>Alpha")
  (parameterize ((*tmm-short-cuts* '()) (*tmm-mid-prompt* "=>")
                 (*tmm-shortcut-style* '(downcase upcase))
                 (*tmm-shortcut-words* 2))
    (map car (tmm-add-shortcuts
              (list (cons "Alpha" (cons 'a tmm-test-foo))
                    (cons "Alpha" (cons 'b tmm-test-foo)))))))

(test-equal "get-display-property returns the requested display specification"
  '(:width 10)
  (get-display-property 0 'space
                        (propertize "x" 'display (cons 'space (list ':width 10)))))

(test-equal "tmm-get-keymap reads a menu item and aligns its key binding"
  (list "Foo Item               C-c C-f" 'mykey #t
        "Plain Label            C-c C-f" 'mykey5 #t)
  (with-test-buffer
    (lambda ()
      (define-key *default-keymap* (kbd "C-c C-f") tmm-test-foo)
      (parameterize ((*tmm-km-list* '()) (*tmm-table-undef* '())
                     (*tmm-mid-prompt* "==>"))
        (tmm-get-keymap
         (cons 'mykey (list 'menu-item "Foo Item" tmm-test-foo ':visible #t)))
        (let ((a (car (*tmm-km-list*))))
          (*tmm-km-list* '())
          (tmm-get-keymap (cons 'mykey5 (cons "Plain Label" tmm-test-foo)))
          (let ((b (car (*tmm-km-list*))))
            (list (car a) (cadr a) (eq? (cddr a) tmm-test-foo)
                  (car b) (cadr b) (eq? (cddr b) tmm-test-foo))))))))

(test-equal "tmm-get-keymap drops invisible items and marks disabled ones ignore"
  '(() (("Disabled" mykey2 . ignore)))
  (with-test-buffer
    (lambda ()
      (parameterize ((*tmm-km-list* '()) (*tmm-table-undef* '())
                     (*tmm-mid-prompt* "==>"))
        (tmm-get-keymap
         (cons 'mykey (list 'menu-item "Hidden" tmm-test-bar ':visible '(not 't))))
        (let ((hidden (*tmm-km-list*)))
          (*tmm-km-list* '())
          (tmm-get-keymap
           (cons 'mykey2 (list 'menu-item "Disabled" tmm-test-bar
                               ':enable '(not 't))))
          (list hidden (*tmm-km-list*)))))))

(test-equal "tmm-prompt returns the default command without executing it"
  tmm-test-foo
  (with-test-buffer
    (lambda ()
      (let ((m (make-sparse-keymap)))
        (define-key m (vector 'a) (cons "Alpha" tmm-test-foo))
        (define-key m (vector 'b) (cons "Beta" tmm-test-bar))
        (parameterize ((*tmm-mid-prompt* "==>"))
          (tmm-prompt m #f 'a #t))))))

(test-equal "tmm-prompt runs the chosen command with the default item"
  'foo-ran
  (with-test-buffer
    (lambda ()
      (set! result #f)
      (let ((m (make-sparse-keymap)))
        (define-key m (vector 'a) (cons "Alpha" tmm-test-foo))
        (define-key m (vector 'b) (cons "Beta" tmm-test-bar))
        (parameterize ((*tmm-mid-prompt* "==>"))
          (tmm-prompt m #f 'a))
        result))))

(test-equal "tmm-prompt reads a shortcut from the minibuffer"
  'bar-ran
  (with-test-buffer
    (lambda ()
      (set! result #f)
      (let ((m (make-sparse-keymap)))
        (define-key m (vector 'a) (cons "Alpha" tmm-test-foo))
        (define-key m (vector 'b) (cons "Beta" tmm-test-bar))
        (set!test-display-script *test-display* (list 98))
        (parameterize ((*tmm-mid-prompt* "==>"))
          (tmm-prompt m))
        result))))

(test-equal "tmm-define-keys installs the shortcut keys in the local map"
  '(#t #f #t #f)
  (with-test-buffer
    (lambda ()
      (let ((old (current-local-map)))
        (parameterize ((*tmm-short-cuts* (list 97 98))
                       (*tmm-shortcut-style* '(downcase upcase))
                       (*tmm-mid-prompt* "==>")
                       (*tmm-shortcut-inside-entry* #f))
          (tmm-define-keys #f)
          (let ((m (current-local-map)))
            (list (eq? (lookup-key m (vector 97)) 'tmm-shortcut)
                  (lookup-key m (vector 65))
                  (eq? (lookup-key m (vector 98)) 'tmm-shortcut)
                  (lookup-key m (vector 99)))))))))

(test-equal "tmm--shorten-space-width shortens the display space by two"
  (list '(:width 8) "Foo    C-c" '(display (space :width 8)))
  (let* ((s (concat "Foo" (propertize (make-string 4 #\space)
                                      'display (cons 'space (list ':width 10)))
                    "C-c")))
    (tmm--shorten-space-width s)
    (list (get-display-property 3 'space s) s (text-properties-at 3 s))))

(test-equal "tmm--completion-setup-hook strips the completions heading"
  "  a==>Alpha\n"
  (let ((buf (get-buffer-create "*Completions*")))
    (with-current-buffer buf
      (erase-buffer)
      (insert "Header\n\n  a==>Alpha\n")
      (put-text-property 9 15 'mouse-face 'highlight))
    (parameterize ((*tmm-c-prompt* "x") (*tmm-completion-prompt* #f)
                   (*tmm-mid-prompt* "==>"))
      (tmm--completion-setup-hook buf))
    (with-current-buffer buf (buffer-string))))

(test-equal "tmm--completion-setup-hook inserts the configured prompt"
  "Prompt character right before '==>' \nHeader\n\n  a==>Alpha\n"
  (let ((buf (get-buffer-create "*Completions*")))
    (with-current-buffer buf
      (erase-buffer)
      (insert "Header\n\n  a==>Alpha\n")
      (put-text-property 9 15 'mouse-face 'highlight))
    (parameterize ((*tmm-c-prompt* "x")
                   (*tmm-completion-prompt* "Prompt %s\n")
                   (*tmm-shortcut-inside-entry* #f)
                   (*tmm-mid-prompt* "==>"))
      (tmm--completion-setup-hook buf))
    (with-current-buffer buf (buffer-string))))

(test-end "schemacs_tmm")
