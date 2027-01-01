(in-package #:app-package-backend-pwa/tests)

(deftest the-manifest
  (with-fixture (dir bundle)
    (let ((manifest (json-protocol:decode
                     (web-manifest (application dir :desktop-entry
                                                (make-desktop-entry
                                                 :categories '("Utility")
                                                 :mime-types '("text/csv" "text/x-other")
                                                 :url-schemes '("web+hello" "hello" "mailto")))
                                   (make-pwa-backend :short-name "Hello"
                                                     :display :minimal-ui
                                                     :theme-color "#1f3a5f"
                                                     :file-extensions '(("text/csv" ".csv")))))))
      (ok (equal "Hello & <World>" (field manifest "name")))
      (ok (equal "Hello" (field manifest "short_name")))
      (ok (equal "Says \"hello\"" (field manifest "description")))
      (ok (equal '("./" "./" "minimal-ui" "#1f3a5f" "#ffffff" "en")
                 (mapcar (lambda (key) (field manifest key))
                         '("start_url" "scope" "display" "theme_color" "background_color"
                           "lang"))))
      (ok (not (nth-value 1 (gethash "id" manifest)))
          "an id would be resolved against the origin")
      (ok (equalp '(("icons/icon-192.png" "192x192" "any")
                    ("icons/icon-512.png" "512x512" "any")
                    ("icons/maskable-512.png" "512x512" "maskable"))
                  (map 'list (lambda (icon)
                               (list (field icon "src") (field icon "sizes")
                                     (field icon "purpose")))
                       (field manifest "icons"))))
      (ok (equalp #("utility") (field manifest "categories")))
      (ok (= 1 (length (field manifest "file_handlers"))))
      (ok (equalp #(".csv") (field manifest "file_handlers" 0 "accept" "text/csv")))
      (ok (equalp '("web+hello" "mailto")
                  (map 'list (lambda (handler) (field handler "protocol"))
                       (field manifest "protocol_handlers")))))
    (let ((manifest (json-protocol:decode
                     (web-manifest (application dir) (make-pwa-backend)))))
      (ok (equal "Hello & <World>" (field manifest "short_name")))
      (ok (notany (lambda (key) (nth-value 1 (gethash key manifest)))
                  '("categories" "file_handlers" "protocol_handlers"))))))

(deftest the-page
  (with-fixture (dir bundle)
    (let* ((html (index-page (application dir)
                             (make-pwa-backend :styles '("style.css") :scripts '("page.js"))))
           (page (html-protocol:parse html)))
      (flet ((attributes (selector attribute)
               (mapcar (lambda (element) (html-protocol:element-attr element attribute))
                       (html-protocol:select page selector))))
        (ok (eql 0 (search "<!DOCTYPE html>" html)))
        (ok (equal "Hello & <World>"
                   (html-protocol:element-text (first (html-protocol:select page "title"))))
            "names are escaped")
        (ok (equal '("manifest.webmanifest" "favicon.ico" "icons/icon-192.png" "style.css")
                   (attributes "link" "href")))
        (ok (equal '("pwa.js" "page.js") (attributes "script" "src"))
            "pwa.js comes before the scripts that use it")
        (ok (equal '("app") (attributes "div" "id")))))))

(deftest the-worker
  (with-fixture (dir bundle)
    (let ((app (application dir :payloads
                            (list (literal "b.toml" "b = 1" :configuration)
                                  (literal "a.toml" "a = 1" :configuration)))))
      (let ((constants (constant (worker-script app (make-pwa-backend
                                                     :worker-scripts '("wire.js"))))))
        (ok (equalp #("miser-worker.js" "js/modules.js" "wire.js") (field constants "scripts")))
        (ok (equal "app.mir.gz" (field constants "world")))
        (ok (equalp #("config/a.toml" "config/b.toml") (field constants "configuration")))
        (ok (equal "hello:start" (field constants "start")))
        (ok (equal "hello:entry" (field constants "entry")))
        (ok (eq :null (field constants "threads"))))
      (let ((constants (constant (worker-script app (make-pwa-backend
                                                     :pack-world nil :threads 4
                                                     :entry-function "hello:other")))))
        (ok (equal "app.mir" (field constants "world")))
        (ok (equal "miser-worker-threads.js" (field constants "scripts" 0)))
        (ok (eql 4 (field constants "threads")))
        (ok (equal "hello:other" (field constants "entry")))))))

(deftest a-function-that-saves-the-world
  (with-fixture (dir bundle)
    (flet ((constants (&rest options)
             (constant (tree-file-string
                        (stage-application (application dir) (apply #'make-pwa-backend options))
                        "worker.js"))))
      (ok (eq :null (field (constants) "save")) "there is none")
      (write-file dir "bundle/bundle.sexp"
                  (manifest-text :keep-functions '("hello:start" "hello:entry" "hello:save")))
      (ok (equal "hello:save" (field (constants) "save")))
      (ok (equal "hello:start" (field (constants :save-function "hello:start") "save")))
      (ok (equal '(:function-not-kept)
                 (kinds (application dir) (make-pwa-backend :save-function "hello:dump"))))
      (testing "a saved world belongs to one build"
        (let ((build (field (constants) "build")))
          (ok (= 16 (length build)))
          (ok (equal build (field (constants) "build")))
          (ng (equal build (field (constants :theme-color "#000000") "build")))
          (write-file dir "bundle/app.mir" "another world")
          (ng (equal build (field (constants) "build"))))))))

(deftest the-service-worker
  (let ((app (make-application :name "hello" :version "1"))
        (tree (make-install-tree)))
    (dolist (path '("index.html" "app.mir" "js/a b.js" "data/board.json" "doc/manual.html"
                    "licenses/x" "_headers" ".well-known/x" "js/.map"))
      (tree-add-file tree path path))
    (let* ((build (constant (service-worker app tree)))
           (digest (field build "digest")))
      (ok (equal "hello" (field build "name")))
      (ok (equalp #("app.mir" "index.html" "js/a b.js") (field build "files"))
          "data, documents and the host's own files are not kept")
      (flet ((digest-with (path content)
               (handler-bind ((duplicate-tree-path #'continue))
                 (tree-add-file tree path content))
               (field (constant (service-worker app tree)) "digest")))
        (ok (equal digest (digest-with "data/board.json" "another board"))
            "a file that is not kept makes no new version")
        (let ((changed (digest-with "app.mir" "another world")))
          (ok (not (equal digest changed)))
          (ok (equal digest (digest-with "app.mir" "app.mir")) "the same files, the same name")
          (ok (not (equal digest (digest-with "new.js" "")))))))))

(deftest the-page-script
  (with-fixture (dir bundle)
    (flet ((constants (&rest options)
             (constant (page-script (application dir) (apply #'make-pwa-backend options)))))
      (ok (search "new version" (field (constants) "updateNotice")))
      (ok (eq nil (field (constants) "saves")))
      (ok (eq t (field (constants :save-function "hello:start") "saves")))
      (let ((constants (constants :update-notice nil :threads 2)))
        (ok (eq :null (field constants "updateNotice")))
        (ok (eq t (field constants "threads")))))))

(defun node-there-p ()
  (ignore-errors (zerop (nth-value 2 (uiop:run-program '("node" "--version")
                                                       :ignore-error-status t)))))

(deftest the-scripts-under-node
  (if (node-there-p)
      (multiple-value-bind (output errors status)
          (uiop:run-program
           (list "node" (uiop:native-namestring
                         (asdf:system-relative-pathname "app-package-backend-pwa"
                                                        "tests/scripts-test.js")))
           :output :string :error-output :string :ignore-error-status t)
        (ok (zerop status) (format nil "~a~a" output errors)))
      (skip "no Node.js here")))

(deftest the-headers
  (ok (equal '(("Cache-Control" . "no-cache")) (response-headers (make-pwa-backend))))
  (ok (equal '("Cache-Control" "Cross-Origin-Opener-Policy" "Cross-Origin-Embedder-Policy")
             (mapcar #'first (response-headers (make-pwa-backend :threads 4))))))
