import hardware.Client

/-A minimal model of the Converged interface framework.
   Source: whitepaper/struct/technology/converged/architecture.md -/
namespace Converged

-- The service provides access to specified entities via the RPC interface.
structure Service where
  name : String
  entityNames : List String
  deriving Repr

-- Describes the type of object; individual instances are stored outside the interface.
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
  objectIds : List String -- selected objects; empty for new object
  actions : List ObjectAction
  deriving Repr

-- A projection works with one or more object types through a service.
structure Projection where
  name : String
  service : String
  objects : List ObjectUse
  deriving Repr

-- Surface integrates projections; direct calls between Surfaces are not covered.
structure Surface where
  name : String
  projections : List Projection
  deriving Repr

-- The proposed minimum, and not a statement of support by a ready-made implementation.
structure WebSubset where
  html : List String
  css : List String
  webAPIs : List String
  deriving Repr

def minimalWeb : WebSubset :=
  ⟨["div", "span", "button", "input"],
   ["display", "color", "background-color"],
   ["DOM", "events"]⟩

-- The components of the environment are named explicitly; their implementation has not yet been modeled.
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

-- The device and display method are separate: the browser itself is not hardware.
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

-- Abstract loading by name; receiving and executing code is not modeled.
def loadSurface (framework : Framework) (name : String) : Option Framework :=
  match framework.available.find? (fun surface => surface.name == name) with
  | none => none
  | some surface => some { framework with loaded := framework.loaded ++ [surface] }

example : loadSurface ⟨⟨.desktop, .browser⟩, .platform, [], []⟩ "missing" = none := rfl

end Converged
