;; `(schemacs button)` - `lisp/button.el`: wireless buttons made of text
;; properties or overlays, their types, and the commands that push and
;; move between them.
;;
;; The expectations that say what Emacs answers were measured with
;; `emacs -Q --batch' on 31.1 first (the `text' group's `("hello"
;; my-type 1 6 t t 3 "hi")' and the overlay button's `("world" button 7
;; 12 clicked)' are its own); the rest is this tree's machinery
;; exercised headlessly.

(import
 (scheme base)
 (only (srfi 64) test-assert test-equal test-begin test-end)
 (only (oop goops) make)
 (only (schemacs test-display) <test-display>)
 (only (schemacs dispnew) current-display)
 (only (schemacs frame) new-frame *current-frame* *echo-area-buffer*
       *default-frame-alist* frame-selected-window set-window-buffer!
       *frame-list*)
 (only (schemacs buffer) allocate-buffer *current-buffer*
       with-current-buffer current-buffer erase-buffer)
 (only (schemacs editfns) insert goto-char point)
 (only (schemacs textprop) get-text-property)
 (only (schemacs intervals) get put)
 (only (schemacs marker) marker-position)
 (only (schemacs keymap) lookup-key)
 (only (schemacs button)
       define-button-type button-category-symbol button-type-put
       button-type-get button-type-subtype-p button-map button-buffer-map
       button-start button-end button-get button-put button-at button-label
       button-type button-has-type-p button-activate push-button
       make-button insert-button make-text-button insert-text-button
       next-button previous-button forward-button backward-button
       buttonize buttonize-region unbuttonize-region))

(define *display* (make <test-display>))
(current-display *display*)
(*default-frame-alist* (cons '(menu-bar-lines . 0) (*default-frame-alist*)))
(define ed (allocate-buffer))
(define frame (new-frame ed 40 100))

(parameterize ((*current-frame* frame) (*echo-area-buffer* #f)
               (*frame-list* (list frame)))
  (set-window-buffer! (frame-selected-window frame) ed)
  (*current-buffer* ed)

  ;;--------------------------------------------------------------
  ;; Types - `button.el:113'-`:181'
  ;;--------------------------------------------------------------
  (test-begin "schemacs_button_types")

  (define-button-type 'sx-plain
    'action (lambda (button) 'pressed)
    'help-echo "hi")

  (test-assert "a type's category is an uninterned symbol"
               (let ((catsym (button-category-symbol 'sx-plain)))
                 (and (symbol? catsym)
                      ;; `(string-append (symbol-name 'sx-plain)
                      ;; "-button")', as the C makes it.
                      (equal? (symbol->string catsym) "sx-plain-button"))))

  (test-equal "a subtype inherits its supertype's properties, copied"
              (list #t "hi" 'sx-plain)
              (let ((catsym (button-category-symbol 'sx-plain)))
                (list (procedure? (get catsym 'action))
                      (get catsym 'help-echo)
                      (get catsym 'type))))

  (define-button-type 'sx-sub ':supertype 'sx-plain)
  (test-equal "button-type-subtype-p walks the chain"
              '(#t #f)
              (list (button-type-subtype-p 'sx-sub 'sx-plain)
                    (button-type-subtype-p 'sx-plain 'sx-sub)))

  (test-equal "and a type is a subtype of itself"
              #t
              (button-type-subtype-p 'sx-plain 'sx-plain))

  (button-type-put 'sx-plain 'extra 'a-value)
  (test-equal "button-type-put writes the type's category, not its name"
              (list 'a-value #f)
              (list (button-type-get 'sx-plain 'extra)
                    (get 'sx-plain 'extra)))

  (test-end "schemacs_button_types")

  ;;--------------------------------------------------------------
  ;; Text-property buttons
  ;;--------------------------------------------------------------
  (test-begin "schemacs_button_text")

  (insert "hello world")
  (define b1 (make-text-button 1 6 'type 'sx-plain))

  (test-equal "make-text-button labels the text it covers"
              "hello"
              (button-label b1))
  (test-equal "and answers the type it was made with"
              'sx-plain
              (button-type b1))
  (test-equal "its bounds are the ones given"
              '(1 6)
              (list (button-start b1) (button-end b1)))
  (test-equal "it has its type and the default type"
              '(#t #t)
              (list (button-has-type-p b1 'button)
                    (button-has-type-p b1 'sx-plain)))
  (test-equal "button-at inside the text answers a marker there"
              3
              (let ((at (button-at 3)))
                (and at (marker-position at))))
  (test-equal "and nothing in the space between buttons"
              #f
              (button-at 8))
  (test-equal "a property comes from the type through `category'"
              "hi"
              (button-get b1 'help-echo))
  (test-equal "the type's category is the text's `category' property"
              (button-category-symbol 'sx-plain)
              (get-text-property 1 'category))

  ;; `button (list t)' is what `make-text-button' puts on the text, as
  ;; the C's "(put-text-property beg end 'button (list t))" does.
  (test-equal "the button property is a one-element list"
              '(#t)
              (get-text-property 1 'button))

  ;; An overlay button without a type is a `button': `make-button' puts
  ;; the `default-button' category on it, whose own type is `button'.
  (define b2 (make-button 7 12 'action (lambda (button) 'clicked)))
  (test-equal "an overlay button without a type is a `button'"
              (list "world" 'button 7 12 'clicked)
              (list (button-label b2) (button-type b2)
                    (button-start b2) (button-end b2)
                    (button-activate b2)))

  ;; `button-data' is what the action is called with instead.
  (define clicked '())
  (let ((b (make-text-button
            1 6 'type 'sx-plain
            'button-data 'the-data
            'action (lambda (arg) (set! clicked arg) 'done))))
    (test-equal "button-data is passed to the action"
                '(done the-data)
                (list (button-activate b) clicked)))

  (test-end "schemacs_button_text")

  ;;--------------------------------------------------------------
  ;; Pushing, moving, wrapping and skipping
  ;;--------------------------------------------------------------
  (test-begin "schemacs_button_move")

  (erase-buffer)
  (insert "one xx two")
  (make-text-button 1 4 'action (lambda (b) 'first))
  (make-text-button 8 11 'action (lambda (b) 'second))

  (test-equal "next-button finds the following button"
              "two"
              (button-label (next-button 1)))
  (test-equal "previous-button the preceding one"
              "one"
              (button-label (previous-button 9)))
  (test-equal "and nothing past the last button"
              #f
              (next-button 11))

  (goto-char 1)
  (test-equal "forward-button moves to the Nth button's start"
              (list 8 "two")
              (let ((button (forward-button 1)))
                (list (point) (button-label button))))
  (test-equal "backward-button moves back"
              1
              (begin (backward-button 1) (point)))

  ;; From the last button, a wrapped forward search comes back to the
  ;; first.
  (goto-char 8)
  (test-equal "WRAP continues from the other end"
              "one"
              (button-label (forward-button 1 #t)))
  (test-equal "and NO-ERROR answers nil instead of signalling"
              #f
              (begin (goto-char 11)
                     (forward-button 1 #f #f #t)))

  ;; A `skip' button is stepped over.
  (make-text-button 6 7 'action (lambda (b) 'skip) 'skip #t)
  (goto-char 1)
  (test-equal "a `skip' button is not counted"
              "two"
              (button-label (forward-button 1 #f #f #t)))

  ;; `push-button' at a position runs the action and answers t; with no
  ;; button there it answers nil and does nothing.
  (define pushed '())
  (make-text-button 1 4 'action (lambda (x) (set! pushed 'yes)))
  (test-equal "push-button runs the action and answers t"
              '(#t yes)
              (list (push-button 2) pushed))
  (test-equal "with no button at POS it answers nil"
              #f
              (push-button 5))

  (test-end "schemacs_button_move")

  ;;--------------------------------------------------------------
  ;; The commands' keymaps - `button.el:58'-`:80'
  ;;--------------------------------------------------------------
  (test-begin "schemacs_button_keys")

  (test-assert "RET and mouse-2 are push-button in button-map"
               (and (eq? (lookup-key button-map (vector 13)) push-button)
                    (eq? (lookup-key button-map (vector 'mouse-2))
                         push-button)))
  (test-assert "TAB and backtab are the movers in button-buffer-map"
               (and (eq? (lookup-key button-buffer-map (vector 9))
                         forward-button)
                    (eq? (lookup-key button-buffer-map (vector 'backtab))
                         backward-button)))
  ;; and `button-map`'s parent is `button-buffer-map`, so a button's own
  ;; `keymap` property answers TAB too.
  (test-equal "button-map inherits button-buffer-map"
              #t
              (eq? (lookup-key button-map (vector 9)) forward-button))

  (test-end "schemacs_button_keys")

  ;;--------------------------------------------------------------
  ;; `buttonize' and `unbuttonize-region' - `button.el:610'-`:640'
  ;;--------------------------------------------------------------
  (test-begin "schemacs_buttonize")

  (let ((s (buttonize "click" (lambda (b) 'z))))
    ;; `button--properties` (`button.el:654') puts `t` in both `button`
    ;; and `category` - not the `default-button` category the
    ;; constructors use, since buttonize supplies every property itself.
    (test-assert "buttonize makes a string button"
                 (and (get-text-property 0 'button s)
                      (get-text-property 0 'category s)
                      (procedure? (get-text-property 0 'action s)))))

  (erase-buffer)
  (insert "abc")
  (buttonize-region 1 4 (lambda (b) 'z))
  (test-assert "buttonize-region buttons a region"
               (and (button-at 2) #t))
  (unbuttonize-region 1 4)
  (test-equal "and unbuttonize-region removes it"
              #f
              (button-at 2))

  (test-end "schemacs_buttonize"))
