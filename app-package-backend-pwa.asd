(defsystem "app-package-backend-pwa"
  :version "0.2.0"
  :description "app-package-protocol backend: an installable web application that runs a Lisp image in a web worker and starts offline"
  :author "Nikolai Matiushev"
  :license "MIT"
  :depends-on ((:version "app-package-protocol" "0.3.0")
               (:version "compression-protocol" "0.17.0")
               (:version "crypto-protocol/digest" "0.12.0")
               (:version "encoding-protocol" "0.13.0")
               (:version "html-protocol" "0.7.0")
               (:version "image-protocol" "0.5.0")
               (:version "json-protocol" "0.22.1"))
  :pathname "src"
  :serial t
  :components ((:file "package")
               (:file "backend")
               (:file "features")
               (:file "text")
               (:file "stage")
               (:file "problems")
               (:file "build")
               (:module "web"
                :pathname "../web/"
                :components ((:static-file "worker.js")
                             (:static-file "sw.js")
                             (:static-file "pwa.js"))))
  :in-order-to ((test-op (test-op "app-package-backend-pwa/tests"))))

(defsystem "app-package-backend-pwa/tests"
  :depends-on ("app-package-backend-pwa"
               "compression-backend-chipz"
               "html-backend-plump"
               (:version "image-backend-lisp" "0.2.0")
               (:version "rove" "0.15.1")
               (:version "rove-fixtures" "0.1.2"))
  :pathname "tests"
  :serial t
  :components ((:file "package")
               (:file "text-test")
               (:file "features-test")
               (:file "problems-test")
               (:file "package-test"))
  :perform (test-op (o c)
             (unless (symbol-call :rove :run c)
               (error "Tests failed: ~A" (component-name c)))))
