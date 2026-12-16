;; Tests for `(schemacs eshell em-prompt)': GNU Emacs's `lisp/eshell/em-prompt.el'.
;; Expectations marked Emacs were measured on installed GNU Emacs 31.1.

(import (scheme base) (scheme write)
        (only (srfi 64) test-assert test-equal test-begin test-end)
        (only (schemacs subr) with-temp-buffer)
        (only (schemacs buffer) current-buffer set!buffer-default-directory)
        (only (schemacs editfns) insert point point-min point-max goto-char)
        (only (schemacs textprop) put-text-property get-text-property)
        (only (schemacs fns) copy-sequence)
        (only (schemacs keymap) keymapp)
        (only (schemacs search) search-forward)
        (only (schemacs eshell esh-cmd)
              set!eshell-last-command-status)
        (only (schemacs eshell em-prompt)
              *eshell-prompt-function* *eshell-prompt-regexp*
              *eshell-highlight-prompt* eshell-prompt-mode-map
              eshell-prompt-repeat-map eshell--append-text-property
              eshell-next-prompt eshell-previous-prompt
              eshell-forward-paragraph eshell-backward-paragraph
              eshell-bol-ignoring-prompt eshell-prompt-initialize
              eshell-prompt-mode))

(test-begin "schemacs_eshell_em_prompt")

(test-equal "option defaults"
  (list (string-append "^[^#$" "\n" "]* [#$] ") #t #t)
  (list (*eshell-prompt-regexp*) (*eshell-highlight-prompt*)
        (procedure? (*eshell-prompt-function*))))

(test-equal "default prompt function uses pwd and status"
  "/tmp $ "
  (with-temp-buffer
    (set!buffer-default-directory (current-buffer) "/tmp/")
    (set!eshell-last-command-status 0)
    ((*eshell-prompt-function*))))

(test-equal "default prompt function includes a failed command's status"
  "/tmp [1] $ "
  (with-temp-buffer
    (set!buffer-default-directory (current-buffer) "/tmp/")
    (set!eshell-last-command-status 1)
    ((*eshell-prompt-function*))))

(test-equal "eshell--append-text-property appends list values"
  '(a b)
  (let ((s (copy-sequence "hello")))
    (put-text-property 0 5 'foo '(a) s)
    (eshell--append-text-property 0 5 'foo '(b) s)
    (get-text-property 0 'foo s)))

(test-equal "eshell--append-text-property leaves non-list values alone"
  'keep
  (let ((s (copy-sequence "hello")))
    (put-text-property 0 5 'foo 'keep s)
    (eshell--append-text-property 0 5 'foo '(b) s)
    (get-text-property 0 'foo s)))

(test-equal "prompt navigation skips to the prompt field boundaries"
  '(8 1 1)
  (with-temp-buffer
    (insert "hello $ echo hi\n")
    (put-text-property 1 8 'field 'prompt)
    (goto-char 1)
    (eshell-next-prompt 1)
    (let ((a (point)))
      (goto-char 1)
      (eshell-previous-prompt 1)
      (let ((b (point)))
        (goto-char 1)
        (eshell-bol-ignoring-prompt 1)
        (list a b (point))))))

(test-equal "eshell-forward-paragraph and backward-paragraph stop at prompts"
  '(6 18 6)
  (with-temp-buffer
    (insert "out1\n$ cmd1\nout2\n$ cmd2\nout3\n")
    (goto-char (point-min))
    (search-forward "$ ")
    (put-text-property (- (point) 2) (point) 'field 'prompt)
    (search-forward "$ ")
    (put-text-property (- (point) 2) (point) 'field 'prompt)
    (goto-char 1)
    (eshell-forward-paragraph 1)
    (let ((a (point)))
      (eshell-forward-paragraph 1)
      (let ((b (point)))
        (eshell-backward-paragraph 1)
        (list a b (point))))))

(test-assert "eshell-prompt-mode-map binds prompt navigation"
  (and (keymapp eshell-prompt-mode-map)
       (keymapp eshell-prompt-repeat-map)))

(test-end)
