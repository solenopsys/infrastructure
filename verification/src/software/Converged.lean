import hardware.Client

/- Минимальная модель интерфейсного фреймворка Converged.
   Источник: whitepaper/struct/technology/converged/architecture.md -/
namespace Converged

-- Сервис предоставляет доступ к указанным сущностям через интерфейс RPC.
structure Service where
  name : String
  entityNames : List String
  deriving Repr

-- Описывает тип объекта; отдельные экземпляры хранятся вне интерфейса.
structure ObjectType where
  name : String
  entityName : String
  deriving Repr

inductive ObjectAction where
  | display
  | create
  deriving Repr

structure ObjectUse where
  objectType : ObjectType
  objectIds : List String -- выбранные объекты; пусто для нового объекта
  actions : List ObjectAction
  deriving Repr

-- Проекция работает с одним или несколькими типами объектов через сервис.
structure Projection where
  name : String
  service : String
  objects : List ObjectUse
  deriving Repr

-- Surface объединяет проекции; прямые вызовы между Surface не описываются.
structure Surface where
  name : String
  projections : List Projection
  deriving Repr

-- Предлагаемый минимум, а не утверждение о поддержке готовой реализацией.
structure WebSubset where
  html : List String
  css : List String
  webAPIs : List String
  deriving Repr

def minimalWeb : WebSubset :=
  ⟨["div", "span", "button", "input"],
   ["display", "color", "background-color"],
   ["DOM", "events"]⟩

-- Компоненты среды названы явно; их реализация пока не моделируется.
structure MicroBrowser where
  browserEngine : String
  javascriptEngine : String
  wasmEngine : String
  web : WebSubset
  deriving Repr

def revolutionBrowser : MicroBrowser :=
  ⟨"HTML/CSS engine", "zRun", "zWasm", minimalWeb⟩

inductive MobilePlatform where
  | ios
  | android
  | harmonyOS
  | other (name : String)
  deriving Repr

inductive Environment where
  | browser
  | mobileWebView (platform : MobilePlatform)
  | revolution (browser : MicroBrowser)
  deriving Repr

-- Устройство и способ отображения разделены: браузер сам не является железом.
structure Presentation where
  device : ClientHardware.Device
  environment : Environment
  deriving Repr

inductive Connection where
  | platform
  | localCluster
  | directDevice
  deriving Repr

structure Framework where
  presentation : Presentation
  connection : Connection
  available : List Surface
  loaded : List Surface
  deriving Repr

-- Абстрактная загрузка по имени; получение и исполнение кода не моделируются.
def loadSurface (framework : Framework) (name : String) : Option Framework :=
  match framework.available.find? (fun surface => surface.name == name) with
  | none => none
  | some surface => some { framework with loaded := framework.loaded ++ [surface] }

example : loadSurface ⟨⟨.desktop, .browser⟩, .platform, [], []⟩ "missing" = none := rfl

end Converged
