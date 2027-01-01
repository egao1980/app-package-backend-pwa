(defpackage #:app-package-backend-pwa/tests
  (:use #:cl #:rove #:app-package-protocol #:app-package-backend-pwa)
  (:import-from #:rove-fixtures #:deffixture #:with-fixture #:yield))

(in-package #:app-package-backend-pwa/tests)

(defvar *directory-counter* 0)

(defun write-file (directory relative content)
  "Write CONTENT, a string, to RELATIVE under DIRECTORY."
  (let ((path (merge-pathnames relative directory)))
    (ensure-directories-exist path)
    (with-open-file (out path :direction :output :if-exists :supersede
                              :external-format :utf-8)
      (write-string content out))
    path))

(defun manifest-text (&rest overrides)
  "The bundle.sexp of cl-repo bundle --target emscripten/wasm32 (0.59.0)."
  (with-standard-io-syntax
    (prin1-to-string
     (append overrides
             '(:bundle-format 1 :name "app" :system "hello" :version "1.2.3"
               :executable nil :os "emscripten" :arch "wasm32" :world "app.mir"
               :keep-functions ("hello:start" "hello:entry")
               :vm ("miser-worker.js" "miser-worker.wasm")
               :data ("js/modules.js" "js/js-bridge.js"))))))

(deffixture bundle ()
  ;; A stand-in for the directory that cl-repo bundle writes, and the application's files.
  (let ((dir (merge-pathnames
              (format nil "pwa-test-~36R-~D/" (random (expt 36 8)) (incf *directory-counter*))
              (uiop:temporary-directory))))
    (write-file dir "bundle/app.mir" "the world the world the world the world the world")
    (write-file dir "bundle/bundle.sexp" (manifest-text))
    (write-file dir "bundle/miser-worker.js" "const createMiser = null;")
    (write-file dir "bundle/miser-worker.wasm" "wasm")
    (write-file dir "bundle/js/modules.js" "importScripts('js/js-bridge.js');")
    (write-file dir "bundle/js/js-bridge.js" "const jsBridge = null;")
    (write-file dir "www/page.js" "pwa.start();")
    (write-file dir "www/style.css" "body { margin: 0 }")
    (yield dir)
    (uiop:delete-directory-tree dir :validate t :if-does-not-exist :ignore)))

(defun png (side &optional (red 200) (green 30) (blue 40))
  "The PNG octets of a square of one colour."
  (let ((pixels (make-array (* 4 side side) :element-type '(unsigned-byte 8)
                                            :initial-element 255)))
    (loop for index from 0 below (length pixels) by 4
          do (replace pixels (list red green blue) :start1 index))
    (image-protocol:encode-image
     (image-protocol:make-image :width side :height side :format :rgba :pixels pixels)
     :png)))

(defparameter *icon* (png 512))

(defun application (directory &rest options &key payloads &allow-other-keys)
  "A web application over the fixture's DIRECTORY. PAYLOADS are added to its own."
  (apply #'make-application
         (append (uiop:remove-plist-key :payloads options)
                 (list :name "hello" :version "1.2.3" :display-name "Hello & <World>"
                       :summary "Says \"hello\""
                       :payloads (list* (make-payload
                                         :source (merge-pathnames "bundle/" directory)
                                         :role :program)
                                        (make-payload
                                         :source (merge-pathnames "www/" directory))
                                        payloads)
                       :entry-points (list (make-entry-point :name "hello"
                                                             :executable "app.mir"
                                                             :kind :gui))
                       :icons (make-icon-set :sources (list *icon*))))))

(defun literal (path content &optional (role :resource))
  (make-payload :source content :destination path :role role))

(defun constant (script)
  "The value of the constant that SCRIPT starts with."
  (json-protocol:decode (subseq script (+ 3 (search " = " script))
                                (search (format nil ";~%") script))))

(defun field (object &rest keys)
  "The value below KEYS, names and indices, in a decoded JSON value."
  (loop for key in keys
        for value = (if (integerp key) (elt object key) (gethash key object))
          then (if (integerp key) (elt value key) (gethash key value))
        finally (return value)))

(defun file-paths (tree)
  (loop for entry in (tree-entries tree)
        when (eq :file (tree-entry-type entry))
          collect (tree-entry-path entry)))

(defun kinds (application backend)
  (mapcar #'problem-kind (application-problems application backend)))
