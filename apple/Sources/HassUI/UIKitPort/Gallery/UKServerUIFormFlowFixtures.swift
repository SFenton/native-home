#if os(iOS) && DEBUG
import Foundation

/// Exact Studio corpus bytes used by the form-flow gallery and parity tests; stripped from Release builds.
@MainActor
enum UKServerUIFormFlowFixtures {
    static let publication = Data(#"""
{"envelopeVersion":"2.0","publisherId":"publisher-demo","revision":1,"updatedAt":"2026-11-13T16:00:00Z","publishedAt":"2026-11-13T16:01:00Z","capabilities":["sh.actions.navigation@1","sh.assets.publisher@1","sh.backdrop@1","sh.bindings@1","sh.chrome@1","sh.collection@1","sh.composition@1","sh.conditions@1","sh.enabled-when@1","sh.form-camera@1","sh.form-flow@1","sh.form@1","sh.grid@1","sh.operands@1","sh.page@1","sh.power-toggle@1","sh.rules@1","sh.sheet@1","sh.shell@1","sh.symbols@1","sh.text@1","sh.tiles@1","sh.visible-when@1"],"assetManifestSha256":"9aee7dd449988eba3f8b622b2769ef5d507d6755df521319701602d06c0db245","document":{"schemaVersion":"2.0","id":"document-demo","name":"Composition Sample","theme":{"appearance":"dark","tokens":"canonical@1","typography":"dynamic-type@1","background":{"type":"downloaded","assetId":"asset-mosaic","recipe":"house-r3@1","blur":{"type":"fixed","percent":50},"scrim":{"type":"canonical@1"},"motion":"stationary@1","reducedTransparency":"canonical-base@1"}},"navigation":{"initialPageId":"page-orbit","initialTabId":"tab-alpha","initialArguments":{},"tabs":[{"id":"tab-alpha","label":"Canvas","icon":{"type":"sf-symbol","name":"square.grid.2x2","rendering":"canonical","unavailable":"fallback"},"pageId":"page-orbit","arguments":{}},{"id":"tab-beta","label":"Shelf","icon":{"type":"sf-symbol","name":"square.stack","rendering":"canonical","unavailable":"fallback"},"pageId":"page-lattice","arguments":{}}],"policy":{"type":"canonical-shell@1","tabSwitch":"preserve-cut@1","reselect":"pop-root-then-scroll@1","stackMotion":"canonical-stack@1","restoration":"scene@1","selectionWhileModal":"reject"},"chrome":{"groups":[{"id":"chrome-navigation","placement":"leading","horizontal":"separate-circles@1","vertical":"shared@1","items":[{"id":"chrome-menu","type":"shell-menu","label":"Sections","icon":{"type":"sf-symbol","name":"line.3.horizontal","rendering":"canonical","unavailable":"fallback"},"visibility":"root-when-menu-available"},{"id":"chrome-inspect","type":"button","label":"Inspect","menuLabel":"Inspect Sample","icon":{"type":"sf-symbol","name":"info.circle","rendering":"canonical","unavailable":"fallback"},"visibility":"root-only","priority":"normal","rail":"eligible","badge":{"type":"none"},"action":{"type":"push","pageId":"page-echo","arguments":{},"origin":"sender","duplicate":"reuse-nearest"}}]},{"id":"chrome-utilities","placement":"trailing","horizontal":"separate-circles@1","vertical":"shared@1","items":[{"id":"chrome-palette","type":"button","label":"Palette","menuLabel":"Open Palette","icon":{"type":"sf-symbol","name":"slider.horizontal.3","rendering":"canonical","unavailable":"fallback"},"visibility":"always","priority":"required","rail":"eligible","badge":{"type":"none"},"action":{"type":"present","modalId":"modal-swatch","arguments":{},"ifPresented":"reject"}}]}]}},"pages":[{"id":"page-orbit","title":"Canvas","icon":{"type":"sf-symbol","name":"square.grid.2x2","rendering":"canonical","unavailable":"fallback"},"parameters":{},"navigation":{"type":"stack"},"layout":{"type":"column","padding":{"top":{"type":"token","name":"m"},"leading":{"type":"token","name":"l"},"bottom":{"type":"token","name":"m"},"trailing":{"type":"token","name":"l"}},"spacing":{"type":"token","name":"xl"},"maxWidth":{"type":"unbounded"},"scroll":"content-fit@1","chrome":"canonical-page@1","ground":"host"},"toolbar":{"type":"inherit"},"components":[{"id":"node-orbit-grid","type":"tile-grid","title":"Sample Controls","layout":{"span":1},"props":{"minimum":"tile@1","maxColumns":4,"spacing":{"type":"token","name":"m"},"equalRowHeights":false,"shortRow":"share","fold":"page"},"children":[{"id":"node-output","type":"action-tile","title":"Sample Output","icon":{"type":"sf-symbol","name":"power","rendering":"canonical","unavailable":"fallback"},"layout":{"span":1},"binding":{"sourceId":"source-power","projection":"power-tile@1"},"props":{"family":"lights","bodyActionId":"power","actionOrder":["power"],"stateText":"provider","feedback":"policy"},"action":{"type":"domain","sourceId":"source-power","intent":"power.toggle","feedback":"policy","confirmation":{"type":"policy"}}},{"id":"node-open-echo","type":"navigation-tile","title":"Inspect Sample","icon":{"type":"sf-symbol","name":"info.circle","rendering":"canonical","unavailable":"fallback"},"layout":{"span":1},"props":{"family":"neutral","selected":"navigation-path","subtitle":{"type":"literal","value":"Open an arbitrary page"}},"action":{"type":"push","pageId":"page-echo","arguments":{},"origin":"sender","duplicate":"reuse-nearest"}}]},{"id":"items-0","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-group-a","template":"rows","loadingText":"Loading","emptyText":"Empty"}},{"id":"items-1","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-all","template":"rows","loadingText":"Loading","emptyText":"Empty"}},{"id":"items-2","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-group-b","template":"rows","loadingText":"Loading","emptyText":"Empty"}},{"id":"items-3","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-group-c","template":"rows","loadingText":"Loading","emptyText":"Empty"}},{"id":"items-4","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-group-d","template":"rows","loadingText":"Loading","emptyText":"Empty"}},{"id":"items-5","title":"Items","type":"collection","layout":{"span":1},"props":{"providerId":"records-example-items-group-e","template":"rows","loadingText":"Loading","emptyText":"Empty"}}]},{"id":"page-lattice","title":"Shelf","icon":{"type":"sf-symbol","name":"square.stack","rendering":"canonical","unavailable":"fallback"},"parameters":{},"navigation":{"type":"stack"},"layout":{"type":"column","padding":{"top":{"type":"token","name":"m"},"leading":{"type":"token","name":"l"},"bottom":{"type":"token","name":"m"},"trailing":{"type":"token","name":"l"}},"spacing":{"type":"token","name":"xl"},"maxWidth":{"type":"unbounded"},"scroll":"content-fit@1","chrome":"canonical-page@1","ground":"host"},"toolbar":{"type":"inherit"},"components":[{"id":"node-shelf-copy","type":"text","title":"Shelf Description","layout":{"span":1},"props":{"value":{"type":"literal","value":"This tab owns an independent navigation path."},"style":"body","unavailableText":"Description unavailable"}},{"id":"node-shelf-detail","type":"navigation-tile","title":"Inspect Sample","icon":{"type":"sf-symbol","name":"info.circle","rendering":"canonical","unavailable":"fallback"},"layout":{"span":1},"props":{"family":"neutral","selected":"navigation-path","subtitle":{"type":"literal","value":"The same page definition, in this tab"}},"action":{"type":"push","pageId":"page-echo","arguments":{},"origin":"sender","duplicate":"reuse-nearest"}}]},{"id":"page-echo","title":"Sample Detail","icon":{"type":"sf-symbol","name":"info.circle","rendering":"canonical","unavailable":"fallback"},"parameters":{},"navigation":{"type":"stack"},"layout":{"type":"column","padding":{"top":{"type":"token","name":"m"},"leading":{"type":"token","name":"l"},"bottom":{"type":"token","name":"m"},"trailing":{"type":"token","name":"l"}},"spacing":{"type":"token","name":"xl"},"maxWidth":{"type":"unbounded"},"scroll":"content-fit@1","chrome":"canonical-page@1","ground":"host"},"toolbar":{"type":"inherit"},"components":[{"id":"form-flow-fixture","title":"Flow","type":"form","layout":{"span":1},"props":{"flow":{"draft":[{"key":"barcode","kind":"text","maxLength":64},{"key":"manual","kind":"boolean","initial":{"type":"literal","value":false}},{"key":"name","kind":"text","maxLength":200},{"key":"brand","kind":"text","maxLength":200},{"key":"quantity","kind":"number","initial":{"type":"literal","value":1},"bounds":{"min":1,"max":999,"step":1}},{"key":"expiryManual","kind":"boolean","initial":{"type":"literal","value":false}},{"key":"hasExpiry","kind":"boolean","initial":{"type":"literal","value":false}},{"key":"expiry","kind":"date"},{"key":"prepared","kind":"boolean","initial":{"type":"literal","value":false}},{"key":"productId","kind":"number"},{"key":"location","kind":"choice","initial":{"type":"literal","value":"group_a"},"options":[{"value":"group_a","label":"Group A"},{"value":"group_b","label":"Group B"},{"value":"group_c","label":"Group C"},{"value":"group_d","label":"Group D"},{"value":"group_e","label":"Group E"},{"value":"other","label":"Other"}]}],"steps":[{"id":"barcode","instructions":[{"type":"choose","cases":[{"when":{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"manual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"barcode"},"as":"string","missing":"unavailable"}}]},"then":{"type":"literal","value":"Review or enter the product name before continuing."}}],"otherwise":{"type":"literal","value":"Use the product barcode to look up item details."}},{"type":"choose","cases":[{"when":{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"manual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"barcode"},"as":"string","missing":"unavailable"}}]},"then":{"type":"literal","value":""}}],"otherwise":{"type":"literal","value":"Center the barcode inside the camera window and hold steady."}}],"groups":[{"id":"camera","visibleWhen":{"type":"all","of":[{"type":"not","of":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"manual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}},{"type":"not","of":{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"barcode"},"as":"string","missing":"unavailable"}}}]},"fields":[{"key":"barcode","label":"Live barcode camera feed","control":"camera","camera":{"type":"detect","formats":["org.gs1.EAN-13","org.gs1.EAN-8","org.gs1.UPC-E","org.iso.Code128"],"cooldownMs":800,"activityText":"Looking for a Barcode","onValue":[{"type":"run","operation":"resolve"}]}},{"id":"manualName","label":"Manually Enter Name","control":"button","do":[{"type":"set","key":"manual","value":{"type":"operand","value":{"type":"literal","value":true}}}]}]},{"id":"item","visibleWhen":{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"manual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"barcode"},"as":"string","missing":"unavailable"}}]},"fields":[{"key":"name","label":"Product Name","control":"text","required":true},{"id":"scanAgain","label":"Scan Barcode Again","control":"button","do":[{"type":"cancel","operation":"resolve"},{"type":"cancel","operation":"prepare"},{"type":"set","key":"barcode","value":{"type":"clear"}},{"type":"set","key":"name","value":{"type":"clear"}},{"type":"set","key":"productId","value":{"type":"clear"}},{"type":"set","key":"manual","value":{"type":"operand","value":{"type":"literal","value":false}}}]}]}],"primary":{"label":{"type":"choose","cases":[{"when":{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"manual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"barcode"},"as":"string","missing":"unavailable"}},{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"name"},"as":"string","missing":"unavailable"}}]},"then":{"type":"literal","value":"Next"}}],"otherwise":{"type":"literal","value":"Skip Barcode"}},"enabledWhen":{"type":"all","of":[{"type":"not","of":{"type":"operation","id":"resolve","is":["running"]}},{"type":"any","of":[{"type":"not","of":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"manual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}},{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"name"},"as":"string","missing":"unavailable"}}]}]},"do":[{"type":"run","operation":"prepare"},{"type":"next"}]}},{"id":"expiry","instructions":[{"type":"choose","cases":[{"when":{"type":"all","of":[{"type":"not","of":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"expiryManual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}},{"type":"not","of":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"hasExpiry"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}}]},"then":{"type":"literal","value":"Take a clear photo of the printed expiration date."}},{"when":{"type":"operation","id":"readExpiry","is":["succeeded"]},"then":{"type":"literal","value":"Review or adjust the expiration date before continuing."}}],"otherwise":{"type":"literal","value":"Enter the expiration date manually, or read it from the camera."}},{"type":"choose","cases":[{"when":{"type":"all","of":[{"type":"not","of":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"expiryManual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}},{"type":"not","of":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"hasExpiry"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}}]},"then":{"type":"literal","value":"Center it inside the camera window and keep the label flat."}}],"otherwise":{"type":"literal","value":""}}],"groups":[{"id":"camera","visibleWhen":{"type":"all","of":[{"type":"not","of":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"expiryManual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}},{"type":"not","of":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"hasExpiry"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}}]},"fields":[{"id":"photo","label":"Live expiration date camera feed","control":"camera","camera":{"type":"photo","maxSide":1600,"quality":0.8,"shutterLabel":"Read Expiration Date","onCapture":[{"type":"run","operation":"readExpiry"}]}},{"id":"manualDate","label":"Manually Enter Expiration Date","control":"button","do":[{"type":"set","key":"expiryManual","value":{"type":"operand","value":{"type":"literal","value":true}}}]}]},{"id":"expiration","visibleWhen":{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"expiryManual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"hasExpiry"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}]},"fields":[{"key":"hasExpiry","label":"Expiration Date","control":"toggle"},{"key":"expiry","label":"Expires","control":"date","visibleWhen":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"hasExpiry"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}},{"id":"readAgain","label":"Read Expiration Date","control":"button","do":[{"type":"set","key":"expiryManual","value":{"type":"operand","value":{"type":"literal","value":false}}},{"type":"set","key":"hasExpiry","value":{"type":"operand","value":{"type":"literal","value":false}}}]}]},{"id":"quick","title":{"type":"literal","value":"Quick Expiration Dates"},"visibleWhen":{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"expiryManual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"hasExpiry"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}]},"fields":[{"key":"expiry","id":"expiryQuick","label":"Expires In","control":"date-presets","presets":[{"label":"3 Days","add":{"days":3}},{"label":"1 Week","add":{"days":7}},{"label":"1 Month","add":{"months":1}},{"label":"6 Months","add":{"months":6}},{"label":"1 Year","add":{"months":12}}],"also":[{"type":"set","key":"hasExpiry","value":{"type":"operand","value":{"type":"literal","value":true}}}]}]}],"primary":{"label":{"type":"choose","cases":[{"when":{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"expiryManual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"expiry"},"as":"string","missing":"unavailable"}}]},"then":{"type":"literal","value":"Next"}}],"otherwise":{"type":"literal","value":"Skip Expiration"}},"enabledWhen":{"type":"all","of":[{"type":"not","of":{"type":"operation","id":"readExpiry","is":["running"]}},{"type":"any","of":[{"type":"not","of":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"expiryManual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}},{"type":"not","of":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"hasExpiry"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}},{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"expiry"},"as":"string","missing":"unavailable"}}]}]},"do":[{"type":"next"}]}},{"id":"review","instructions":[{"type":"format","pattern":"Confirm the item details before adding it to your {loc}.","args":{"loc":{"type":"map","of":{"type":"read","from":{"type":"draft","key":"location"},"as":"string","missing":"unavailable"},"cases":[{"equals":"group_a","then":{"type":"literal","value":"group a"}},{"equals":"group_b","then":{"type":"literal","value":"group b"}},{"equals":"group_c","then":{"type":"literal","value":"group_c"}},{"equals":"group_d","then":{"type":"literal","value":"group d"}},{"equals":"group_e","then":{"type":"literal","value":"group_e"}},{"equals":"other","then":{"type":"literal","value":"library"}}],"otherwise":{"type":"literal","value":"library"}}}}],"groups":[{"id":"item","fields":[{"key":"name","label":"Product Name","control":"text","required":true},{"key":"quantity","label":"Quantity","control":"number"}]},{"id":"location","title":{"type":"literal","value":"Where should it be stored?"},"footer":{"type":"choose","cases":[{"when":{"type":"touched","key":"location"},"then":{"type":"literal","value":"Location selected manually."}},{"when":{"type":"any","of":[{"type":"operation","id":"prepare","is":["running"]},{"type":"operation","id":"suggest","is":["running"]}]},"then":{"type":"literal","value":"Checking previous items and the best storage location…"}},{"when":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"suggest","path":["location"]},"as":"string","missing":"unavailable"},"right":{"type":"literal","value":"unknown"}},"then":{"type":"literal","value":"No confident match; using the app default."}},{"when":{"type":"in","value":{"type":"read","from":{"type":"result","operation":"suggest","path":["source"]},"as":"string","missing":"unavailable"},"in":[{"type":"literal","value":"history_barcode"},{"type":"literal","value":"history_name"}]},"then":{"type":"literal","value":"Selected from your previous the catalog entries."}},{"when":{"type":"operation","id":"suggest","is":["succeeded"]},"then":{"type":"literal","value":"Suggested for this product by the catalog."}},{"when":{"type":"operation","id":"suggest","is":["failed"]},"then":{"type":"literal","value":"Storage suggestion unavailable; using the app default."}}],"otherwise":{"type":"literal","value":"Using the app default until the catalog finds a better match."}},"fields":[{"key":"location","label":"Location","control":"choice"}]},{"id":"expiration","fields":[{"key":"hasExpiry","label":"Expiration Date","control":"toggle"},{"key":"expiry","label":"Expires","control":"date","visibleWhen":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"hasExpiry"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}}]},{"id":"prepared","fields":[{"key":"prepared","label":"Prepared Food","control":"toggle"}]}],"primary":{"label":{"type":"literal","value":"Add Item"},"do":[{"type":"submit"}]}}],"operations":[{"id":"resolve","kind":"response","service":"demo_catalog.lookup_code","timeoutSeconds":15,"mode":"blocking","busyText":{"type":"literal","value":"Looking Up Product"},"data":[{"key":"barcode","value":{"type":"read","from":{"type":"draft","key":"barcode"},"as":"string","missing":"unavailable"}}],"failureText":{"type":"literal","value":"Unable to resolve barcode."},"assign":[{"key":"name","policy":"always","when":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"resolve","path":["found"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},"value":{"type":"choose","cases":[{"when":{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"resolve","path":["product","name"]},"as":"string","missing":"unavailable"}},"then":{"type":"read","from":{"type":"result","operation":"resolve","path":["product","name"]},"as":"string","missing":"unavailable"}},{"when":{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"resolve","path":["product","product_name"]},"as":"string","missing":"unavailable"}},"then":{"type":"read","from":{"type":"result","operation":"resolve","path":["product","product_name"]},"as":"string","missing":"unavailable"}}],"otherwise":{"type":"read","from":{"type":"result","operation":"resolve","path":["product","title"]},"as":"string","missing":"unavailable"}}},{"key":"brand","policy":"always","when":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"resolve","path":["found"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},"value":{"type":"choose","cases":[{"when":{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"resolve","path":["product","brand"]},"as":"string","missing":"unavailable"}},"then":{"type":"read","from":{"type":"result","operation":"resolve","path":["product","brand"]},"as":"string","missing":"unavailable"}}],"otherwise":{"type":"read","from":{"type":"result","operation":"resolve","path":["product","brands"]},"as":"string","missing":"unavailable"}}},{"key":"prepared","policy":"untouched","when":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"resolve","path":["found"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},"value":{"type":"read","from":{"type":"result","operation":"resolve","path":["product","prepared_food"]},"as":"boolean","missing":"unavailable"}},{"key":"productId","policy":"always","when":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"resolve","path":["found"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},"value":{"type":"read","from":{"type":"result","operation":"resolve","path":["product","id"]},"as":"number","missing":"unavailable"}}],"status":[{"when":{"type":"all","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"resolve","path":["found"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"name"},"as":"string","missing":"unavailable"}}]},"severity":"info","text":{"type":"format","pattern":"Found {name}.","args":{"name":{"type":"read","from":{"type":"draft","key":"name"},"as":"string","missing":"unavailable"}}}},{"severity":"warning","text":{"type":"format","pattern":"No barcode match found for {code}.","args":{"code":{"type":"read","from":{"type":"draft","key":"barcode"},"as":"string","missing":"unavailable"}}}}],"then":["prepare"]},{"id":"prepare","kind":"response","service":"demo_catalog.prepare_entry","timeoutSeconds":15,"mode":"background","reuse":"same-input","blocksSubmit":true,"when":{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"name"},"as":"string","missing":"unavailable"}},"data":[{"pick":["barcode","category","image_url","default_quantity","unit","notes","package_unit","nutriments"],"from":{"operation":"resolve","path":["product"]}},{"key":"barcode","value":{"type":"read","from":{"type":"draft","key":"barcode"},"as":"string","missing":"unavailable"}},{"key":"brand","value":{"type":"read","from":{"type":"draft","key":"brand"},"as":"string","missing":"unavailable"}},{"key":"name","value":{"type":"read","from":{"type":"draft","key":"name"},"as":"string","missing":"unavailable"}},{"key":"prepared_food","value":{"type":"read","from":{"type":"draft","key":"prepared"},"as":"boolean","missing":"unavailable"},"when":{"type":"touched","key":"prepared"}},{"key":"product_id","value":{"type":"read","from":{"type":"draft","key":"productId"},"as":"number","missing":"unavailable"}}],"failWhen":{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"prepare","path":["success"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":false}},{"type":"not","of":{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"prepare","path":["id"]},"as":"number","missing":"unavailable"}}},{"type":"not","of":{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"prepare","path":["product_fingerprint"]},"as":"string","missing":"unavailable"}}}]},"failureText":{"type":"choose","cases":[{"when":{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"prepare","path":["message"]},"as":"string","missing":"unavailable"}},"then":{"type":"read","from":{"type":"result","operation":"prepare","path":["message"]},"as":"string","missing":"unavailable"}}],"otherwise":{"type":"literal","value":"Couldn't save this product. Try again."}},"assign":[{"key":"productId","policy":"always","value":{"type":"read","from":{"type":"result","operation":"prepare","path":["id"]},"as":"number","missing":"unavailable"}},{"key":"prepared","policy":"untouched","value":{"type":"read","from":{"type":"result","operation":"prepare","path":["prepared_food"]},"as":"boolean","missing":"unavailable"}}],"then":["suggest"]},{"id":"suggest","kind":"response","service":"demo_catalog.suggest_group","timeoutSeconds":10,"mode":"background","reuse":"same-input","when":{"type":"not","of":{"type":"touched","key":"location"}},"data":[{"key":"mode","value":{"type":"choose","cases":[{"when":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"manual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},"then":{"type":"literal","value":"manual"}}],"otherwise":{"type":"literal","value":"barcode"}}},{"key":"name","value":{"type":"read","from":{"type":"draft","key":"name"},"as":"string","missing":"unavailable"}},{"key":"barcode","value":{"type":"read","from":{"type":"draft","key":"barcode"},"as":"string","missing":"unavailable"}},{"key":"category","value":{"type":"read","from":{"type":"result","operation":"resolve","path":["product","category"]},"as":"string","missing":"unavailable"}},{"key":"product_id","value":{"type":"read","from":{"type":"draft","key":"productId"},"as":"number","missing":"unavailable"}},{"key":"product_fingerprint","value":{"type":"read","from":{"type":"result","operation":"prepare","path":["product_fingerprint"]},"as":"string","missing":"unavailable"}}],"failWhen":{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"suggest","path":["success"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":false}},{"type":"not","of":{"type":"in","value":{"type":"read","from":{"type":"result","operation":"suggest","path":["location"]},"as":"string","missing":"unavailable"},"in":[{"type":"literal","value":"group_a"},{"type":"literal","value":"group_b"},{"type":"literal","value":"group_c"},{"type":"literal","value":"group_d"},{"type":"literal","value":"group_e"},{"type":"literal","value":"other"},{"type":"literal","value":"unknown"}]}}]},"failureText":{"type":"literal","value":""},"assign":[{"key":"location","policy":"untouched","value":{"type":"read","from":{"type":"result","operation":"suggest","path":["location"]},"as":"string","missing":"unavailable"},"when":{"type":"compare","op":"ne","left":{"type":"read","from":{"type":"result","operation":"suggest","path":["location"]},"as":"string","missing":"unavailable"},"right":{"type":"literal","value":"unknown"}}}]},{"id":"readExpiry","kind":"response","service":"demo_catalog.read_date_image","timeoutSeconds":45,"mode":"blocking","busyText":{"type":"literal","value":"Reading Expiration Date"},"data":[{"key":"image","value":{"type":"read","from":{"type":"input"},"as":"string","missing":"unavailable"}}],"failWhen":{"type":"all","of":[{"type":"not","of":{"type":"all","of":[{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["success"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["found"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}]},{"type":"any","of":[{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["expiry_date"]},"as":"string","missing":"unavailable"}},{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["date"]},"as":"string","missing":"unavailable"}}]}]}},{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["error"]},"as":"string","missing":"unavailable"}}]},"failureText":{"type":"choose","cases":[{"when":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["http_code"]},"as":"number","missing":"unavailable"},"right":{"type":"literal","value":429}},"then":{"type":"literal","value":"AI-based expiration date parsing is unavailable. Please enter the expiration date manually or try again later."}},{"when":{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["error"]},"as":"string","missing":"unavailable"}},"then":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["error"]},"as":"string","missing":"unavailable"}}],"otherwise":{"type":"literal","value":"Unable to read expiration date."}},"assign":[{"key":"hasExpiry","policy":"always","when":{"type":"all","of":[{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["success"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["found"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}]},{"type":"any","of":[{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["expiry_date"]},"as":"string","missing":"unavailable"}},{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["date"]},"as":"string","missing":"unavailable"}}]}]},"value":{"type":"literal","value":true}},{"key":"expiry","policy":"always","when":{"type":"all","of":[{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["success"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["found"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}]},{"type":"any","of":[{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["expiry_date"]},"as":"string","missing":"unavailable"}},{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["date"]},"as":"string","missing":"unavailable"}}]}]},"value":{"type":"choose","cases":[{"when":{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["expiry_date"]},"as":"string","missing":"unavailable"}},"then":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["expiry_date"]},"as":"string","missing":"unavailable"}}],"otherwise":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["date"]},"as":"string","missing":"unavailable"}}}],"status":[{"when":{"type":"all","of":[{"type":"any","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["success"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["found"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}]},{"type":"any","of":[{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["expiry_date"]},"as":"string","missing":"unavailable"}},{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"readExpiry","path":["date"]},"as":"string","missing":"unavailable"}}]}]},"severity":"info","text":{"type":"format","pattern":"Expiration date read: {date}.","args":{"date":{"type":"read","from":{"type":"draft","key":"expiry"},"as":"string","missing":"unavailable"}}}},{"severity":"warning","text":{"type":"literal","value":"No expiration date found in that image."}}]},{"id":"add","kind":"response","service":"demo_catalog.save_entry","timeoutSeconds":20,"mode":"blocking","idempotencyKey":"idempotency_key","exitWhileBusy":"confirm","busyText":{"type":"literal","value":"Adding Item"},"data":[{"pick":["category","image_url","default_quantity","unit","notes","package_unit","nutriments"],"from":{"operation":"resolve","path":["product"]}},{"key":"barcode","value":{"type":"read","from":{"type":"draft","key":"barcode"},"as":"string","missing":"unavailable"}},{"key":"brand","value":{"type":"read","from":{"type":"draft","key":"brand"},"as":"string","missing":"unavailable"}},{"key":"location","value":{"type":"read","from":{"type":"draft","key":"location"},"as":"string","missing":"unavailable"}},{"key":"name","value":{"type":"read","from":{"type":"draft","key":"name"},"as":"string","missing":"unavailable"}},{"key":"quantity","value":{"type":"read","from":{"type":"draft","key":"quantity"},"as":"number","missing":"unavailable"}},{"key":"expiry_date","value":{"type":"read","from":{"type":"draft","key":"expiry"},"as":"string","missing":"unavailable"},"when":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"hasExpiry"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}}},{"key":"expiry_user_set","value":{"type":"literal","value":true},"when":{"type":"all","of":[{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"hasExpiry"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"expiry"},"as":"string","missing":"unavailable"}}]}},{"key":"prepared_food","value":{"type":"read","from":{"type":"draft","key":"prepared"},"as":"boolean","missing":"unavailable"},"when":{"type":"touched","key":"prepared"}},{"key":"product_id","value":{"type":"read","from":{"type":"draft","key":"productId"},"as":"number","missing":"unavailable"}}],"failWhen":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"result","operation":"add","path":["success"]},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":false}},"failureText":{"type":"choose","cases":[{"when":{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"add","path":["message"]},"as":"string","missing":"unavailable"}},"then":{"type":"read","from":{"type":"result","operation":"add","path":["message"]},"as":"string","missing":"unavailable"}},{"when":{"type":"exists","value":{"type":"read","from":{"type":"result","operation":"add","path":["error"]},"as":"string","missing":"unavailable"}},"then":{"type":"read","from":{"type":"result","operation":"add","path":["error"]},"as":"string","missing":"unavailable"}}],"otherwise":{"type":"format","pattern":"Unable to add this item to {loc}.","args":{"loc":{"type":"map","of":{"type":"read","from":{"type":"draft","key":"location"},"as":"string","missing":"unavailable"},"cases":[{"equals":"group_a","then":{"type":"literal","value":"Group A"}},{"equals":"group_b","then":{"type":"literal","value":"Group B"}},{"equals":"group_c","then":{"type":"literal","value":"Group C"}},{"equals":"group_d","then":{"type":"literal","value":"Group D"}},{"equals":"group_e","then":{"type":"literal","value":"Group E"}},{"equals":"other","then":{"type":"literal","value":"Other"}}],"otherwise":{"type":"literal","value":"Other"}}}}}}],"submit":{"operation":"add","ensure":["prepare"],"requires":{"type":"exists","value":{"type":"read","from":{"type":"draft","key":"name"},"as":"string","missing":"unavailable"}},"requiresText":{"type":"format","pattern":"Product name is required before adding to {loc}.","args":{"loc":{"type":"map","of":{"type":"read","from":{"type":"draft","key":"location"},"as":"string","missing":"unavailable"},"cases":[{"equals":"group_a","then":{"type":"literal","value":"Group A"}},{"equals":"group_b","then":{"type":"literal","value":"Group B"}},{"equals":"group_c","then":{"type":"literal","value":"Group C"}},{"equals":"group_d","then":{"type":"literal","value":"Group D"}},{"equals":"group_e","then":{"type":"literal","value":"Group E"}},{"equals":"other","then":{"type":"literal","value":"Other"}}],"otherwise":{"type":"literal","value":"Other"}}}},"done":{"mode":"confirm","title":{"type":"literal","value":"Item Added"},"message":{"type":"format","pattern":"Added to {loc}","args":{"loc":{"type":"map","of":{"type":"read","from":{"type":"draft","key":"location"},"as":"string","missing":"unavailable"},"cases":[{"equals":"group_a","then":{"type":"literal","value":"Group A"}},{"equals":"group_b","then":{"type":"literal","value":"Group B"}},{"equals":"group_c","then":{"type":"literal","value":"Group C"}},{"equals":"group_d","then":{"type":"literal","value":"Group D"}},{"equals":"group_e","then":{"type":"literal","value":"Group E"}},{"equals":"other","then":{"type":"literal","value":"Other"}}],"otherwise":{"type":"literal","value":"Other"}}}}},"refresh":[{"providerId":"records-example-items-group-a"},{"providerId":"records-example-items-all"},{"providerId":"records-example-items-group-b"},{"providerId":"records-example-items-group-c"},{"providerId":"records-example-items-group-d"},{"providerId":"records-example-items-group-e"}]},"unavailableText":"the catalog isn't set up in Home Assistant.","subtitle":{"type":"format","pattern":"{title} · Step {n} of {c}","args":{"n":{"type":"step","part":"number"},"c":{"type":"step","part":"count"},"title":{"type":"map","of":{"type":"step","part":"id"},"cases":[{"equals":"barcode","then":{"type":"choose","cases":[{"when":{"type":"compare","op":"eq","left":{"type":"read","from":{"type":"draft","key":"manual"},"as":"boolean","missing":"unavailable"},"right":{"type":"literal","value":true}},"then":{"type":"literal","value":"Enter Product Name"}}],"otherwise":{"type":"literal","value":"Scan Barcode"}}},{"equals":"expiry","then":{"type":"literal","value":"Expiration Date"}}],"otherwise":{"type":"literal","value":"Review Item"}}}},"exit":{"whileBusy":"cancel","confirm":{"title":"Stop Waiting?","message":"The item may still be added.","confirmLabel":"Stop"},"withChanges":"confirm"}}},"success":{"type":"back"}}]}],"modals":[{"id":"modal-swatch","title":"Palette","icon":{"type":"sf-symbol","name":"slider.horizontal.3","rendering":"canonical","unavailable":"fallback"},"parameters":{},"layout":{"type":"column","padding":{"top":{"type":"token","name":"m"},"leading":{"type":"token","name":"l"},"bottom":{"type":"token","name":"m"},"trailing":{"type":"token","name":"l"}},"spacing":{"type":"token","name":"xl"},"maxWidth":{"type":"unbounded"},"scroll":"content-fit@1","chrome":"canonical-page@1","ground":"host"},"toolbar":{"type":"replace","groups":[]},"presentation":{"type":"sheet","width":"form","height":{"type":"full"},"appearance":"system","placement":"canonical-sheet@1","grabber":"canonical","navigation":"local-stack@1","close":{"type":"close","visibility":"root-only","placement":"trailing","rail":"keep-horizontal-when-allowed","guard":{"type":"none"}}},"components":[{"id":"node-palette-copy","type":"text","title":"Palette Description","layout":{"span":1},"props":{"value":{"type":"literal","value":"This sheet has its own local navigation path."},"style":"body","unavailableText":"Description unavailable"}},{"id":"node-palette-local","type":"navigation-tile","title":"Inspect Here","icon":{"type":"sf-symbol","name":"info.circle","rendering":"canonical","unavailable":"fallback"},"layout":{"span":1},"props":{"family":"neutral","selected":"navigation-path","subtitle":{"type":"literal","value":"Push inside this sheet"}},"action":{"type":"push","pageId":"page-echo","arguments":{},"origin":"sender","duplicate":"reuse-nearest"}},{"id":"node-palette-external","type":"navigation-tile","title":"Inspect on Canvas","icon":{"type":"sf-symbol","name":"arrow.up.right","rendering":"canonical","unavailable":"fallback"},"layout":{"span":1},"props":{"family":"neutral","selected":"navigation-path","subtitle":{"type":"literal","value":"Close, then push in the presenting tab"}},"action":{"type":"dismiss-then-push","destination":{"type":"push","pageId":"page-echo","arguments":{},"origin":"sender","duplicate":"reuse-nearest"}}}]}],"dataSources":[{"id":"source-entity","kind":"ha-entity","entityId":{"type":"literal","value":"switch.demo_lamp"}},{"id":"source-power","kind":"model","model":"power-toggle@1","inputs":{"entityId":{"type":"literal","value":"switch.demo_lamp"}}}],"variables":{},"assets":[{"id":"asset-mosaic","role":"backdrop","source":{"type":"publisher","path":"/api/assets/2c412c2e0fc5fd2dfb587d9f79b77358057ee0be6c2ee2fcf5b56395e8b0e5e2.png"},"sha256":"2c412c2e0fc5fd2dfb587d9f79b77358057ee0be6c2ee2fcf5b56395e8b0e5e2","mimeType":"image/png","byteLength":79,"pixelWidth":2,"pixelHeight":2}],"liveActivities":[]}}

"""#.utf8)
    static let evaluation = Data(#"""
{
  "format": 1,
  "name": "form-flow-add-item-happy",
  "note": "The Add Item flow walks barcode, prepare, suggest, capture, review and successful completion.",
  "subject": {
    "formflow": {
      "draft": [
        {
          "key": "barcode",
          "kind": "text",
          "maxLength": 64
        },
        {
          "key": "manual",
          "kind": "boolean",
          "initial": {
            "type": "literal",
            "value": false
          }
        },
        {
          "key": "name",
          "kind": "text",
          "maxLength": 200
        },
        {
          "key": "brand",
          "kind": "text",
          "maxLength": 200
        },
        {
          "key": "quantity",
          "kind": "number",
          "initial": {
            "type": "literal",
            "value": 1
          },
          "bounds": {
            "min": 1,
            "max": 999,
            "step": 1
          }
        },
        {
          "key": "expiryManual",
          "kind": "boolean",
          "initial": {
            "type": "literal",
            "value": false
          }
        },
        {
          "key": "hasExpiry",
          "kind": "boolean",
          "initial": {
            "type": "literal",
            "value": false
          }
        },
        {
          "key": "expiry",
          "kind": "date"
        },
        {
          "key": "prepared",
          "kind": "boolean",
          "initial": {
            "type": "literal",
            "value": false
          }
        },
        {
          "key": "productId",
          "kind": "number"
        },
        {
          "key": "location",
          "kind": "choice",
          "initial": {
            "type": "literal",
            "value": "group_a"
          },
          "options": [
            {
              "value": "group_a",
              "label": "Group A"
            },
            {
              "value": "group_b",
              "label": "Group B"
            },
            {
              "value": "group_c",
              "label": "Group C"
            },
            {
              "value": "group_d",
              "label": "Group D"
            },
            {
              "value": "group_e",
              "label": "Group E"
            },
            {
              "value": "other",
              "label": "Other"
            }
          ]
        }
      ],
      "steps": [
        {
          "id": "barcode",
          "instructions": [
            {
              "type": "choose",
              "cases": [
                {
                  "when": {
                    "type": "any",
                    "of": [
                      {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "manual"
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      },
                      {
                        "type": "exists",
                        "value": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "barcode"
                          },
                          "as": "string",
                          "missing": "unavailable"
                        }
                      }
                    ]
                  },
                  "then": {
                    "type": "literal",
                    "value": "Review or enter the product name before continuing."
                  }
                }
              ],
              "otherwise": {
                "type": "literal",
                "value": "Use the product barcode to look up item details."
              }
            },
            {
              "type": "choose",
              "cases": [
                {
                  "when": {
                    "type": "any",
                    "of": [
                      {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "manual"
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      },
                      {
                        "type": "exists",
                        "value": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "barcode"
                          },
                          "as": "string",
                          "missing": "unavailable"
                        }
                      }
                    ]
                  },
                  "then": {
                    "type": "literal",
                    "value": ""
                  }
                }
              ],
              "otherwise": {
                "type": "literal",
                "value": "Center the barcode inside the camera window and hold steady."
              }
            }
          ],
          "groups": [
            {
              "id": "camera",
              "visibleWhen": {
                "type": "all",
                "of": [
                  {
                    "type": "not",
                    "of": {
                      "type": "compare",
                      "op": "eq",
                      "left": {
                        "type": "read",
                        "from": {
                          "type": "draft",
                          "key": "manual"
                        },
                        "as": "boolean",
                        "missing": "unavailable"
                      },
                      "right": {
                        "type": "literal",
                        "value": true
                      }
                    }
                  },
                  {
                    "type": "not",
                    "of": {
                      "type": "exists",
                      "value": {
                        "type": "read",
                        "from": {
                          "type": "draft",
                          "key": "barcode"
                        },
                        "as": "string",
                        "missing": "unavailable"
                      }
                    }
                  }
                ]
              },
              "fields": [
                {
                  "key": "barcode",
                  "label": "Live barcode camera feed",
                  "control": "camera",
                  "camera": {
                    "type": "detect",
                    "formats": [
                      "org.gs1.EAN-13",
                      "org.gs1.EAN-8",
                      "org.gs1.UPC-E",
                      "org.iso.Code128"
                    ],
                    "cooldownMs": 800,
                    "activityText": "Looking for a Barcode",
                    "onValue": [
                      {
                        "type": "run",
                        "operation": "resolve"
                      }
                    ]
                  }
                },
                {
                  "id": "manualName",
                  "label": "Manually Enter Name",
                  "control": "button",
                  "do": [
                    {
                      "type": "set",
                      "key": "manual",
                      "value": {
                        "type": "operand",
                        "value": {
                          "type": "literal",
                          "value": true
                        }
                      }
                    }
                  ]
                }
              ]
            },
            {
              "id": "item",
              "visibleWhen": {
                "type": "any",
                "of": [
                  {
                    "type": "compare",
                    "op": "eq",
                    "left": {
                      "type": "read",
                      "from": {
                        "type": "draft",
                        "key": "manual"
                      },
                      "as": "boolean",
                      "missing": "unavailable"
                    },
                    "right": {
                      "type": "literal",
                      "value": true
                    }
                  },
                  {
                    "type": "exists",
                    "value": {
                      "type": "read",
                      "from": {
                        "type": "draft",
                        "key": "barcode"
                      },
                      "as": "string",
                      "missing": "unavailable"
                    }
                  }
                ]
              },
              "fields": [
                {
                  "key": "name",
                  "label": "Product Name",
                  "control": "text",
                  "required": true
                },
                {
                  "id": "scanAgain",
                  "label": "Scan Barcode Again",
                  "control": "button",
                  "do": [
                    {
                      "type": "cancel",
                      "operation": "resolve"
                    },
                    {
                      "type": "cancel",
                      "operation": "prepare"
                    },
                    {
                      "type": "set",
                      "key": "barcode",
                      "value": {
                        "type": "clear"
                      }
                    },
                    {
                      "type": "set",
                      "key": "name",
                      "value": {
                        "type": "clear"
                      }
                    },
                    {
                      "type": "set",
                      "key": "productId",
                      "value": {
                        "type": "clear"
                      }
                    },
                    {
                      "type": "set",
                      "key": "manual",
                      "value": {
                        "type": "operand",
                        "value": {
                          "type": "literal",
                          "value": false
                        }
                      }
                    }
                  ]
                }
              ]
            }
          ],
          "primary": {
            "label": {
              "type": "choose",
              "cases": [
                {
                  "when": {
                    "type": "any",
                    "of": [
                      {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "manual"
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      },
                      {
                        "type": "exists",
                        "value": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "barcode"
                          },
                          "as": "string",
                          "missing": "unavailable"
                        }
                      },
                      {
                        "type": "exists",
                        "value": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "name"
                          },
                          "as": "string",
                          "missing": "unavailable"
                        }
                      }
                    ]
                  },
                  "then": {
                    "type": "literal",
                    "value": "Next"
                  }
                }
              ],
              "otherwise": {
                "type": "literal",
                "value": "Skip Barcode"
              }
            },
            "enabledWhen": {
              "type": "all",
              "of": [
                {
                  "type": "not",
                  "of": {
                    "type": "operation",
                    "id": "resolve",
                    "is": [
                      "running"
                    ]
                  }
                },
                {
                  "type": "any",
                  "of": [
                    {
                      "type": "not",
                      "of": {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "manual"
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      }
                    },
                    {
                      "type": "exists",
                      "value": {
                        "type": "read",
                        "from": {
                          "type": "draft",
                          "key": "name"
                        },
                        "as": "string",
                        "missing": "unavailable"
                      }
                    }
                  ]
                }
              ]
            },
            "do": [
              {
                "type": "run",
                "operation": "prepare"
              },
              {
                "type": "next"
              }
            ]
          }
        },
        {
          "id": "expiry",
          "instructions": [
            {
              "type": "choose",
              "cases": [
                {
                  "when": {
                    "type": "all",
                    "of": [
                      {
                        "type": "not",
                        "of": {
                          "type": "compare",
                          "op": "eq",
                          "left": {
                            "type": "read",
                            "from": {
                              "type": "draft",
                              "key": "expiryManual"
                            },
                            "as": "boolean",
                            "missing": "unavailable"
                          },
                          "right": {
                            "type": "literal",
                            "value": true
                          }
                        }
                      },
                      {
                        "type": "not",
                        "of": {
                          "type": "compare",
                          "op": "eq",
                          "left": {
                            "type": "read",
                            "from": {
                              "type": "draft",
                              "key": "hasExpiry"
                            },
                            "as": "boolean",
                            "missing": "unavailable"
                          },
                          "right": {
                            "type": "literal",
                            "value": true
                          }
                        }
                      }
                    ]
                  },
                  "then": {
                    "type": "literal",
                    "value": "Take a clear photo of the printed expiration date."
                  }
                },
                {
                  "when": {
                    "type": "operation",
                    "id": "readExpiry",
                    "is": [
                      "succeeded"
                    ]
                  },
                  "then": {
                    "type": "literal",
                    "value": "Review or adjust the expiration date before continuing."
                  }
                }
              ],
              "otherwise": {
                "type": "literal",
                "value": "Enter the expiration date manually, or read it from the camera."
              }
            },
            {
              "type": "choose",
              "cases": [
                {
                  "when": {
                    "type": "all",
                    "of": [
                      {
                        "type": "not",
                        "of": {
                          "type": "compare",
                          "op": "eq",
                          "left": {
                            "type": "read",
                            "from": {
                              "type": "draft",
                              "key": "expiryManual"
                            },
                            "as": "boolean",
                            "missing": "unavailable"
                          },
                          "right": {
                            "type": "literal",
                            "value": true
                          }
                        }
                      },
                      {
                        "type": "not",
                        "of": {
                          "type": "compare",
                          "op": "eq",
                          "left": {
                            "type": "read",
                            "from": {
                              "type": "draft",
                              "key": "hasExpiry"
                            },
                            "as": "boolean",
                            "missing": "unavailable"
                          },
                          "right": {
                            "type": "literal",
                            "value": true
                          }
                        }
                      }
                    ]
                  },
                  "then": {
                    "type": "literal",
                    "value": "Center it inside the camera window and keep the label flat."
                  }
                }
              ],
              "otherwise": {
                "type": "literal",
                "value": ""
              }
            }
          ],
          "groups": [
            {
              "id": "camera",
              "visibleWhen": {
                "type": "all",
                "of": [
                  {
                    "type": "not",
                    "of": {
                      "type": "compare",
                      "op": "eq",
                      "left": {
                        "type": "read",
                        "from": {
                          "type": "draft",
                          "key": "expiryManual"
                        },
                        "as": "boolean",
                        "missing": "unavailable"
                      },
                      "right": {
                        "type": "literal",
                        "value": true
                      }
                    }
                  },
                  {
                    "type": "not",
                    "of": {
                      "type": "compare",
                      "op": "eq",
                      "left": {
                        "type": "read",
                        "from": {
                          "type": "draft",
                          "key": "hasExpiry"
                        },
                        "as": "boolean",
                        "missing": "unavailable"
                      },
                      "right": {
                        "type": "literal",
                        "value": true
                      }
                    }
                  }
                ]
              },
              "fields": [
                {
                  "id": "photo",
                  "label": "Live expiration date camera feed",
                  "control": "camera",
                  "camera": {
                    "type": "photo",
                    "maxSide": 1600,
                    "quality": 0.8,
                    "shutterLabel": "Read Expiration Date",
                    "onCapture": [
                      {
                        "type": "run",
                        "operation": "readExpiry"
                      }
                    ]
                  }
                },
                {
                  "id": "manualDate",
                  "label": "Manually Enter Expiration Date",
                  "control": "button",
                  "do": [
                    {
                      "type": "set",
                      "key": "expiryManual",
                      "value": {
                        "type": "operand",
                        "value": {
                          "type": "literal",
                          "value": true
                        }
                      }
                    }
                  ]
                }
              ]
            },
            {
              "id": "expiration",
              "visibleWhen": {
                "type": "any",
                "of": [
                  {
                    "type": "compare",
                    "op": "eq",
                    "left": {
                      "type": "read",
                      "from": {
                        "type": "draft",
                        "key": "expiryManual"
                      },
                      "as": "boolean",
                      "missing": "unavailable"
                    },
                    "right": {
                      "type": "literal",
                      "value": true
                    }
                  },
                  {
                    "type": "compare",
                    "op": "eq",
                    "left": {
                      "type": "read",
                      "from": {
                        "type": "draft",
                        "key": "hasExpiry"
                      },
                      "as": "boolean",
                      "missing": "unavailable"
                    },
                    "right": {
                      "type": "literal",
                      "value": true
                    }
                  }
                ]
              },
              "fields": [
                {
                  "key": "hasExpiry",
                  "label": "Expiration Date",
                  "control": "toggle"
                },
                {
                  "key": "expiry",
                  "label": "Expires",
                  "control": "date",
                  "visibleWhen": {
                    "type": "compare",
                    "op": "eq",
                    "left": {
                      "type": "read",
                      "from": {
                        "type": "draft",
                        "key": "hasExpiry"
                      },
                      "as": "boolean",
                      "missing": "unavailable"
                    },
                    "right": {
                      "type": "literal",
                      "value": true
                    }
                  }
                },
                {
                  "id": "readAgain",
                  "label": "Read Expiration Date",
                  "control": "button",
                  "do": [
                    {
                      "type": "set",
                      "key": "expiryManual",
                      "value": {
                        "type": "operand",
                        "value": {
                          "type": "literal",
                          "value": false
                        }
                      }
                    },
                    {
                      "type": "set",
                      "key": "hasExpiry",
                      "value": {
                        "type": "operand",
                        "value": {
                          "type": "literal",
                          "value": false
                        }
                      }
                    }
                  ]
                }
              ]
            },
            {
              "id": "quick",
              "title": {
                "type": "literal",
                "value": "Quick Expiration Dates"
              },
              "visibleWhen": {
                "type": "any",
                "of": [
                  {
                    "type": "compare",
                    "op": "eq",
                    "left": {
                      "type": "read",
                      "from": {
                        "type": "draft",
                        "key": "expiryManual"
                      },
                      "as": "boolean",
                      "missing": "unavailable"
                    },
                    "right": {
                      "type": "literal",
                      "value": true
                    }
                  },
                  {
                    "type": "compare",
                    "op": "eq",
                    "left": {
                      "type": "read",
                      "from": {
                        "type": "draft",
                        "key": "hasExpiry"
                      },
                      "as": "boolean",
                      "missing": "unavailable"
                    },
                    "right": {
                      "type": "literal",
                      "value": true
                    }
                  }
                ]
              },
              "fields": [
                {
                  "key": "expiry",
                  "id": "expiryQuick",
                  "label": "Expires In",
                  "control": "date-presets",
                  "presets": [
                    {
                      "label": "3 Days",
                      "add": {
                        "days": 3
                      }
                    },
                    {
                      "label": "1 Week",
                      "add": {
                        "days": 7
                      }
                    },
                    {
                      "label": "1 Month",
                      "add": {
                        "months": 1
                      }
                    },
                    {
                      "label": "6 Months",
                      "add": {
                        "months": 6
                      }
                    },
                    {
                      "label": "1 Year",
                      "add": {
                        "months": 12
                      }
                    }
                  ],
                  "also": [
                    {
                      "type": "set",
                      "key": "hasExpiry",
                      "value": {
                        "type": "operand",
                        "value": {
                          "type": "literal",
                          "value": true
                        }
                      }
                    }
                  ]
                }
              ]
            }
          ],
          "primary": {
            "label": {
              "type": "choose",
              "cases": [
                {
                  "when": {
                    "type": "any",
                    "of": [
                      {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "expiryManual"
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      },
                      {
                        "type": "exists",
                        "value": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "expiry"
                          },
                          "as": "string",
                          "missing": "unavailable"
                        }
                      }
                    ]
                  },
                  "then": {
                    "type": "literal",
                    "value": "Next"
                  }
                }
              ],
              "otherwise": {
                "type": "literal",
                "value": "Skip Expiration"
              }
            },
            "enabledWhen": {
              "type": "all",
              "of": [
                {
                  "type": "not",
                  "of": {
                    "type": "operation",
                    "id": "readExpiry",
                    "is": [
                      "running"
                    ]
                  }
                },
                {
                  "type": "any",
                  "of": [
                    {
                      "type": "not",
                      "of": {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "expiryManual"
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      }
                    },
                    {
                      "type": "not",
                      "of": {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "hasExpiry"
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      }
                    },
                    {
                      "type": "exists",
                      "value": {
                        "type": "read",
                        "from": {
                          "type": "draft",
                          "key": "expiry"
                        },
                        "as": "string",
                        "missing": "unavailable"
                      }
                    }
                  ]
                }
              ]
            },
            "do": [
              {
                "type": "next"
              }
            ]
          }
        },
        {
          "id": "review",
          "instructions": [
            {
              "type": "format",
              "pattern": "Confirm the item details before adding it to your {loc}.",
              "args": {
                "loc": {
                  "type": "map",
                  "of": {
                    "type": "read",
                    "from": {
                      "type": "draft",
                      "key": "location"
                    },
                    "as": "string",
                    "missing": "unavailable"
                  },
                  "cases": [
                    {
                      "equals": "group_a",
                      "then": {
                        "type": "literal",
                        "value": "group a"
                      }
                    },
                    {
                      "equals": "group_b",
                      "then": {
                        "type": "literal",
                        "value": "group b"
                      }
                    },
                    {
                      "equals": "group_c",
                      "then": {
                        "type": "literal",
                        "value": "group_c"
                      }
                    },
                    {
                      "equals": "group_d",
                      "then": {
                        "type": "literal",
                        "value": "group d"
                      }
                    },
                    {
                      "equals": "group_e",
                      "then": {
                        "type": "literal",
                        "value": "group_e"
                      }
                    },
                    {
                      "equals": "other",
                      "then": {
                        "type": "literal",
                        "value": "library"
                      }
                    }
                  ],
                  "otherwise": {
                    "type": "literal",
                    "value": "library"
                  }
                }
              }
            }
          ],
          "groups": [
            {
              "id": "item",
              "fields": [
                {
                  "key": "name",
                  "label": "Product Name",
                  "control": "text",
                  "required": true
                },
                {
                  "key": "quantity",
                  "label": "Quantity",
                  "control": "number"
                }
              ]
            },
            {
              "id": "location",
              "title": {
                "type": "literal",
                "value": "Where should it be stored?"
              },
              "footer": {
                "type": "choose",
                "cases": [
                  {
                    "when": {
                      "type": "touched",
                      "key": "location"
                    },
                    "then": {
                      "type": "literal",
                      "value": "Location selected manually."
                    }
                  },
                  {
                    "when": {
                      "type": "any",
                      "of": [
                        {
                          "type": "operation",
                          "id": "prepare",
                          "is": [
                            "running"
                          ]
                        },
                        {
                          "type": "operation",
                          "id": "suggest",
                          "is": [
                            "running"
                          ]
                        }
                      ]
                    },
                    "then": {
                      "type": "literal",
                      "value": "Checking previous items and the best storage location…"
                    }
                  },
                  {
                    "when": {
                      "type": "compare",
                      "op": "eq",
                      "left": {
                        "type": "read",
                        "from": {
                          "type": "result",
                          "operation": "suggest",
                          "path": [
                            "location"
                          ]
                        },
                        "as": "string",
                        "missing": "unavailable"
                      },
                      "right": {
                        "type": "literal",
                        "value": "unknown"
                      }
                    },
                    "then": {
                      "type": "literal",
                      "value": "No confident match; using the app default."
                    }
                  },
                  {
                    "when": {
                      "type": "in",
                      "value": {
                        "type": "read",
                        "from": {
                          "type": "result",
                          "operation": "suggest",
                          "path": [
                            "source"
                          ]
                        },
                        "as": "string",
                        "missing": "unavailable"
                      },
                      "in": [
                        {
                          "type": "literal",
                          "value": "history_barcode"
                        },
                        {
                          "type": "literal",
                          "value": "history_name"
                        }
                      ]
                    },
                    "then": {
                      "type": "literal",
                      "value": "Selected from your previous the catalog entries."
                    }
                  },
                  {
                    "when": {
                      "type": "operation",
                      "id": "suggest",
                      "is": [
                        "succeeded"
                      ]
                    },
                    "then": {
                      "type": "literal",
                      "value": "Suggested for this product by the catalog."
                    }
                  },
                  {
                    "when": {
                      "type": "operation",
                      "id": "suggest",
                      "is": [
                        "failed"
                      ]
                    },
                    "then": {
                      "type": "literal",
                      "value": "Storage suggestion unavailable; using the app default."
                    }
                  }
                ],
                "otherwise": {
                  "type": "literal",
                  "value": "Using the app default until the catalog finds a better match."
                }
              },
              "fields": [
                {
                  "key": "location",
                  "label": "Location",
                  "control": "choice"
                }
              ]
            },
            {
              "id": "expiration",
              "fields": [
                {
                  "key": "hasExpiry",
                  "label": "Expiration Date",
                  "control": "toggle"
                },
                {
                  "key": "expiry",
                  "label": "Expires",
                  "control": "date",
                  "visibleWhen": {
                    "type": "compare",
                    "op": "eq",
                    "left": {
                      "type": "read",
                      "from": {
                        "type": "draft",
                        "key": "hasExpiry"
                      },
                      "as": "boolean",
                      "missing": "unavailable"
                    },
                    "right": {
                      "type": "literal",
                      "value": true
                    }
                  }
                }
              ]
            },
            {
              "id": "prepared",
              "fields": [
                {
                  "key": "prepared",
                  "label": "Prepared Food",
                  "control": "toggle"
                }
              ]
            }
          ],
          "primary": {
            "label": {
              "type": "literal",
              "value": "Add Item"
            },
            "do": [
              {
                "type": "submit"
              }
            ]
          }
        }
      ],
      "operations": [
        {
          "id": "resolve",
          "kind": "response",
          "service": "demo_catalog.lookup_code",
          "timeoutSeconds": 15,
          "mode": "blocking",
          "busyText": {
            "type": "literal",
            "value": "Looking Up Product"
          },
          "data": [
            {
              "key": "barcode",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "barcode"
                },
                "as": "string",
                "missing": "unavailable"
              }
            }
          ],
          "failureText": {
            "type": "literal",
            "value": "Unable to resolve barcode."
          },
          "assign": [
            {
              "key": "name",
              "policy": "always",
              "when": {
                "type": "compare",
                "op": "eq",
                "left": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "resolve",
                    "path": [
                      "found"
                    ]
                  },
                  "as": "boolean",
                  "missing": "unavailable"
                },
                "right": {
                  "type": "literal",
                  "value": true
                }
              },
              "value": {
                "type": "choose",
                "cases": [
                  {
                    "when": {
                      "type": "exists",
                      "value": {
                        "type": "read",
                        "from": {
                          "type": "result",
                          "operation": "resolve",
                          "path": [
                            "product",
                            "name"
                          ]
                        },
                        "as": "string",
                        "missing": "unavailable"
                      }
                    },
                    "then": {
                      "type": "read",
                      "from": {
                        "type": "result",
                        "operation": "resolve",
                        "path": [
                          "product",
                          "name"
                        ]
                      },
                      "as": "string",
                      "missing": "unavailable"
                    }
                  },
                  {
                    "when": {
                      "type": "exists",
                      "value": {
                        "type": "read",
                        "from": {
                          "type": "result",
                          "operation": "resolve",
                          "path": [
                            "product",
                            "product_name"
                          ]
                        },
                        "as": "string",
                        "missing": "unavailable"
                      }
                    },
                    "then": {
                      "type": "read",
                      "from": {
                        "type": "result",
                        "operation": "resolve",
                        "path": [
                          "product",
                          "product_name"
                        ]
                      },
                      "as": "string",
                      "missing": "unavailable"
                    }
                  }
                ],
                "otherwise": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "resolve",
                    "path": [
                      "product",
                      "title"
                    ]
                  },
                  "as": "string",
                  "missing": "unavailable"
                }
              }
            },
            {
              "key": "brand",
              "policy": "always",
              "when": {
                "type": "compare",
                "op": "eq",
                "left": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "resolve",
                    "path": [
                      "found"
                    ]
                  },
                  "as": "boolean",
                  "missing": "unavailable"
                },
                "right": {
                  "type": "literal",
                  "value": true
                }
              },
              "value": {
                "type": "choose",
                "cases": [
                  {
                    "when": {
                      "type": "exists",
                      "value": {
                        "type": "read",
                        "from": {
                          "type": "result",
                          "operation": "resolve",
                          "path": [
                            "product",
                            "brand"
                          ]
                        },
                        "as": "string",
                        "missing": "unavailable"
                      }
                    },
                    "then": {
                      "type": "read",
                      "from": {
                        "type": "result",
                        "operation": "resolve",
                        "path": [
                          "product",
                          "brand"
                        ]
                      },
                      "as": "string",
                      "missing": "unavailable"
                    }
                  }
                ],
                "otherwise": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "resolve",
                    "path": [
                      "product",
                      "brands"
                    ]
                  },
                  "as": "string",
                  "missing": "unavailable"
                }
              }
            },
            {
              "key": "prepared",
              "policy": "untouched",
              "when": {
                "type": "compare",
                "op": "eq",
                "left": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "resolve",
                    "path": [
                      "found"
                    ]
                  },
                  "as": "boolean",
                  "missing": "unavailable"
                },
                "right": {
                  "type": "literal",
                  "value": true
                }
              },
              "value": {
                "type": "read",
                "from": {
                  "type": "result",
                  "operation": "resolve",
                  "path": [
                    "product",
                    "prepared_food"
                  ]
                },
                "as": "boolean",
                "missing": "unavailable"
              }
            },
            {
              "key": "productId",
              "policy": "always",
              "when": {
                "type": "compare",
                "op": "eq",
                "left": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "resolve",
                    "path": [
                      "found"
                    ]
                  },
                  "as": "boolean",
                  "missing": "unavailable"
                },
                "right": {
                  "type": "literal",
                  "value": true
                }
              },
              "value": {
                "type": "read",
                "from": {
                  "type": "result",
                  "operation": "resolve",
                  "path": [
                    "product",
                    "id"
                  ]
                },
                "as": "number",
                "missing": "unavailable"
              }
            }
          ],
          "status": [
            {
              "when": {
                "type": "all",
                "of": [
                  {
                    "type": "compare",
                    "op": "eq",
                    "left": {
                      "type": "read",
                      "from": {
                        "type": "result",
                        "operation": "resolve",
                        "path": [
                          "found"
                        ]
                      },
                      "as": "boolean",
                      "missing": "unavailable"
                    },
                    "right": {
                      "type": "literal",
                      "value": true
                    }
                  },
                  {
                    "type": "exists",
                    "value": {
                      "type": "read",
                      "from": {
                        "type": "draft",
                        "key": "name"
                      },
                      "as": "string",
                      "missing": "unavailable"
                    }
                  }
                ]
              },
              "severity": "info",
              "text": {
                "type": "format",
                "pattern": "Found {name}.",
                "args": {
                  "name": {
                    "type": "read",
                    "from": {
                      "type": "draft",
                      "key": "name"
                    },
                    "as": "string",
                    "missing": "unavailable"
                  }
                }
              }
            },
            {
              "severity": "warning",
              "text": {
                "type": "format",
                "pattern": "No barcode match found for {code}.",
                "args": {
                  "code": {
                    "type": "read",
                    "from": {
                      "type": "draft",
                      "key": "barcode"
                    },
                    "as": "string",
                    "missing": "unavailable"
                  }
                }
              }
            }
          ],
          "then": [
            "prepare"
          ]
        },
        {
          "id": "prepare",
          "kind": "response",
          "service": "demo_catalog.prepare_entry",
          "timeoutSeconds": 15,
          "mode": "background",
          "reuse": "same-input",
          "blocksSubmit": true,
          "when": {
            "type": "exists",
            "value": {
              "type": "read",
              "from": {
                "type": "draft",
                "key": "name"
              },
              "as": "string",
              "missing": "unavailable"
            }
          },
          "data": [
            {
              "pick": [
                "barcode",
                "category",
                "image_url",
                "default_quantity",
                "unit",
                "notes",
                "package_unit",
                "nutriments"
              ],
              "from": {
                "operation": "resolve",
                "path": [
                  "product"
                ]
              }
            },
            {
              "key": "barcode",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "barcode"
                },
                "as": "string",
                "missing": "unavailable"
              }
            },
            {
              "key": "brand",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "brand"
                },
                "as": "string",
                "missing": "unavailable"
              }
            },
            {
              "key": "name",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "name"
                },
                "as": "string",
                "missing": "unavailable"
              }
            },
            {
              "key": "prepared_food",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "prepared"
                },
                "as": "boolean",
                "missing": "unavailable"
              },
              "when": {
                "type": "touched",
                "key": "prepared"
              }
            },
            {
              "key": "product_id",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "productId"
                },
                "as": "number",
                "missing": "unavailable"
              }
            }
          ],
          "failWhen": {
            "type": "any",
            "of": [
              {
                "type": "compare",
                "op": "eq",
                "left": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "prepare",
                    "path": [
                      "success"
                    ]
                  },
                  "as": "boolean",
                  "missing": "unavailable"
                },
                "right": {
                  "type": "literal",
                  "value": false
                }
              },
              {
                "type": "not",
                "of": {
                  "type": "exists",
                  "value": {
                    "type": "read",
                    "from": {
                      "type": "result",
                      "operation": "prepare",
                      "path": [
                        "id"
                      ]
                    },
                    "as": "number",
                    "missing": "unavailable"
                  }
                }
              },
              {
                "type": "not",
                "of": {
                  "type": "exists",
                  "value": {
                    "type": "read",
                    "from": {
                      "type": "result",
                      "operation": "prepare",
                      "path": [
                        "product_fingerprint"
                      ]
                    },
                    "as": "string",
                    "missing": "unavailable"
                  }
                }
              }
            ]
          },
          "failureText": {
            "type": "choose",
            "cases": [
              {
                "when": {
                  "type": "exists",
                  "value": {
                    "type": "read",
                    "from": {
                      "type": "result",
                      "operation": "prepare",
                      "path": [
                        "message"
                      ]
                    },
                    "as": "string",
                    "missing": "unavailable"
                  }
                },
                "then": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "prepare",
                    "path": [
                      "message"
                    ]
                  },
                  "as": "string",
                  "missing": "unavailable"
                }
              }
            ],
            "otherwise": {
              "type": "literal",
              "value": "Couldn't save this product. Try again."
            }
          },
          "assign": [
            {
              "key": "productId",
              "policy": "always",
              "value": {
                "type": "read",
                "from": {
                  "type": "result",
                  "operation": "prepare",
                  "path": [
                    "id"
                  ]
                },
                "as": "number",
                "missing": "unavailable"
              }
            },
            {
              "key": "prepared",
              "policy": "untouched",
              "value": {
                "type": "read",
                "from": {
                  "type": "result",
                  "operation": "prepare",
                  "path": [
                    "prepared_food"
                  ]
                },
                "as": "boolean",
                "missing": "unavailable"
              }
            }
          ],
          "then": [
            "suggest"
          ]
        },
        {
          "id": "suggest",
          "kind": "response",
          "service": "demo_catalog.suggest_group",
          "timeoutSeconds": 10,
          "mode": "background",
          "reuse": "same-input",
          "when": {
            "type": "not",
            "of": {
              "type": "touched",
              "key": "location"
            }
          },
          "data": [
            {
              "key": "mode",
              "value": {
                "type": "choose",
                "cases": [
                  {
                    "when": {
                      "type": "compare",
                      "op": "eq",
                      "left": {
                        "type": "read",
                        "from": {
                          "type": "draft",
                          "key": "manual"
                        },
                        "as": "boolean",
                        "missing": "unavailable"
                      },
                      "right": {
                        "type": "literal",
                        "value": true
                      }
                    },
                    "then": {
                      "type": "literal",
                      "value": "manual"
                    }
                  }
                ],
                "otherwise": {
                  "type": "literal",
                  "value": "barcode"
                }
              }
            },
            {
              "key": "name",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "name"
                },
                "as": "string",
                "missing": "unavailable"
              }
            },
            {
              "key": "barcode",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "barcode"
                },
                "as": "string",
                "missing": "unavailable"
              }
            },
            {
              "key": "category",
              "value": {
                "type": "read",
                "from": {
                  "type": "result",
                  "operation": "resolve",
                  "path": [
                    "product",
                    "category"
                  ]
                },
                "as": "string",
                "missing": "unavailable"
              }
            },
            {
              "key": "product_id",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "productId"
                },
                "as": "number",
                "missing": "unavailable"
              }
            },
            {
              "key": "product_fingerprint",
              "value": {
                "type": "read",
                "from": {
                  "type": "result",
                  "operation": "prepare",
                  "path": [
                    "product_fingerprint"
                  ]
                },
                "as": "string",
                "missing": "unavailable"
              }
            }
          ],
          "failWhen": {
            "type": "any",
            "of": [
              {
                "type": "compare",
                "op": "eq",
                "left": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "suggest",
                    "path": [
                      "success"
                    ]
                  },
                  "as": "boolean",
                  "missing": "unavailable"
                },
                "right": {
                  "type": "literal",
                  "value": false
                }
              },
              {
                "type": "not",
                "of": {
                  "type": "in",
                  "value": {
                    "type": "read",
                    "from": {
                      "type": "result",
                      "operation": "suggest",
                      "path": [
                        "location"
                      ]
                    },
                    "as": "string",
                    "missing": "unavailable"
                  },
                  "in": [
                    {
                      "type": "literal",
                      "value": "group_a"
                    },
                    {
                      "type": "literal",
                      "value": "group_b"
                    },
                    {
                      "type": "literal",
                      "value": "group_c"
                    },
                    {
                      "type": "literal",
                      "value": "group_d"
                    },
                    {
                      "type": "literal",
                      "value": "group_e"
                    },
                    {
                      "type": "literal",
                      "value": "other"
                    },
                    {
                      "type": "literal",
                      "value": "unknown"
                    }
                  ]
                }
              }
            ]
          },
          "failureText": {
            "type": "literal",
            "value": ""
          },
          "assign": [
            {
              "key": "location",
              "policy": "untouched",
              "value": {
                "type": "read",
                "from": {
                  "type": "result",
                  "operation": "suggest",
                  "path": [
                    "location"
                  ]
                },
                "as": "string",
                "missing": "unavailable"
              },
              "when": {
                "type": "compare",
                "op": "ne",
                "left": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "suggest",
                    "path": [
                      "location"
                    ]
                  },
                  "as": "string",
                  "missing": "unavailable"
                },
                "right": {
                  "type": "literal",
                  "value": "unknown"
                }
              }
            }
          ]
        },
        {
          "id": "readExpiry",
          "kind": "response",
          "service": "demo_catalog.read_date_image",
          "timeoutSeconds": 45,
          "mode": "blocking",
          "busyText": {
            "type": "literal",
            "value": "Reading Expiration Date"
          },
          "data": [
            {
              "key": "image",
              "value": {
                "type": "read",
                "from": {
                  "type": "input"
                },
                "as": "string",
                "missing": "unavailable"
              }
            }
          ],
          "failWhen": {
            "type": "all",
            "of": [
              {
                "type": "not",
                "of": {
                  "type": "all",
                  "of": [
                    {
                      "type": "any",
                      "of": [
                        {
                          "type": "compare",
                          "op": "eq",
                          "left": {
                            "type": "read",
                            "from": {
                              "type": "result",
                              "operation": "readExpiry",
                              "path": [
                                "success"
                              ]
                            },
                            "as": "boolean",
                            "missing": "unavailable"
                          },
                          "right": {
                            "type": "literal",
                            "value": true
                          }
                        },
                        {
                          "type": "compare",
                          "op": "eq",
                          "left": {
                            "type": "read",
                            "from": {
                              "type": "result",
                              "operation": "readExpiry",
                              "path": [
                                "found"
                              ]
                            },
                            "as": "boolean",
                            "missing": "unavailable"
                          },
                          "right": {
                            "type": "literal",
                            "value": true
                          }
                        }
                      ]
                    },
                    {
                      "type": "any",
                      "of": [
                        {
                          "type": "exists",
                          "value": {
                            "type": "read",
                            "from": {
                              "type": "result",
                              "operation": "readExpiry",
                              "path": [
                                "expiry_date"
                              ]
                            },
                            "as": "string",
                            "missing": "unavailable"
                          }
                        },
                        {
                          "type": "exists",
                          "value": {
                            "type": "read",
                            "from": {
                              "type": "result",
                              "operation": "readExpiry",
                              "path": [
                                "date"
                              ]
                            },
                            "as": "string",
                            "missing": "unavailable"
                          }
                        }
                      ]
                    }
                  ]
                }
              },
              {
                "type": "exists",
                "value": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "readExpiry",
                    "path": [
                      "error"
                    ]
                  },
                  "as": "string",
                  "missing": "unavailable"
                }
              }
            ]
          },
          "failureText": {
            "type": "choose",
            "cases": [
              {
                "when": {
                  "type": "compare",
                  "op": "eq",
                  "left": {
                    "type": "read",
                    "from": {
                      "type": "result",
                      "operation": "readExpiry",
                      "path": [
                        "http_code"
                      ]
                    },
                    "as": "number",
                    "missing": "unavailable"
                  },
                  "right": {
                    "type": "literal",
                    "value": 429
                  }
                },
                "then": {
                  "type": "literal",
                  "value": "AI-based expiration date parsing is unavailable. Please enter the expiration date manually or try again later."
                }
              },
              {
                "when": {
                  "type": "exists",
                  "value": {
                    "type": "read",
                    "from": {
                      "type": "result",
                      "operation": "readExpiry",
                      "path": [
                        "error"
                      ]
                    },
                    "as": "string",
                    "missing": "unavailable"
                  }
                },
                "then": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "readExpiry",
                    "path": [
                      "error"
                    ]
                  },
                  "as": "string",
                  "missing": "unavailable"
                }
              }
            ],
            "otherwise": {
              "type": "literal",
              "value": "Unable to read expiration date."
            }
          },
          "assign": [
            {
              "key": "hasExpiry",
              "policy": "always",
              "when": {
                "type": "all",
                "of": [
                  {
                    "type": "any",
                    "of": [
                      {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "success"
                            ]
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      },
                      {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "found"
                            ]
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      }
                    ]
                  },
                  {
                    "type": "any",
                    "of": [
                      {
                        "type": "exists",
                        "value": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "expiry_date"
                            ]
                          },
                          "as": "string",
                          "missing": "unavailable"
                        }
                      },
                      {
                        "type": "exists",
                        "value": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "date"
                            ]
                          },
                          "as": "string",
                          "missing": "unavailable"
                        }
                      }
                    ]
                  }
                ]
              },
              "value": {
                "type": "literal",
                "value": true
              }
            },
            {
              "key": "expiry",
              "policy": "always",
              "when": {
                "type": "all",
                "of": [
                  {
                    "type": "any",
                    "of": [
                      {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "success"
                            ]
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      },
                      {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "found"
                            ]
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      }
                    ]
                  },
                  {
                    "type": "any",
                    "of": [
                      {
                        "type": "exists",
                        "value": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "expiry_date"
                            ]
                          },
                          "as": "string",
                          "missing": "unavailable"
                        }
                      },
                      {
                        "type": "exists",
                        "value": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "date"
                            ]
                          },
                          "as": "string",
                          "missing": "unavailable"
                        }
                      }
                    ]
                  }
                ]
              },
              "value": {
                "type": "choose",
                "cases": [
                  {
                    "when": {
                      "type": "exists",
                      "value": {
                        "type": "read",
                        "from": {
                          "type": "result",
                          "operation": "readExpiry",
                          "path": [
                            "expiry_date"
                          ]
                        },
                        "as": "string",
                        "missing": "unavailable"
                      }
                    },
                    "then": {
                      "type": "read",
                      "from": {
                        "type": "result",
                        "operation": "readExpiry",
                        "path": [
                          "expiry_date"
                        ]
                      },
                      "as": "string",
                      "missing": "unavailable"
                    }
                  }
                ],
                "otherwise": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "readExpiry",
                    "path": [
                      "date"
                    ]
                  },
                  "as": "string",
                  "missing": "unavailable"
                }
              }
            }
          ],
          "status": [
            {
              "when": {
                "type": "all",
                "of": [
                  {
                    "type": "any",
                    "of": [
                      {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "success"
                            ]
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      },
                      {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "found"
                            ]
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      }
                    ]
                  },
                  {
                    "type": "any",
                    "of": [
                      {
                        "type": "exists",
                        "value": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "expiry_date"
                            ]
                          },
                          "as": "string",
                          "missing": "unavailable"
                        }
                      },
                      {
                        "type": "exists",
                        "value": {
                          "type": "read",
                          "from": {
                            "type": "result",
                            "operation": "readExpiry",
                            "path": [
                              "date"
                            ]
                          },
                          "as": "string",
                          "missing": "unavailable"
                        }
                      }
                    ]
                  }
                ]
              },
              "severity": "info",
              "text": {
                "type": "format",
                "pattern": "Expiration date read: {date}.",
                "args": {
                  "date": {
                    "type": "read",
                    "from": {
                      "type": "draft",
                      "key": "expiry"
                    },
                    "as": "string",
                    "missing": "unavailable"
                  }
                }
              }
            },
            {
              "severity": "warning",
              "text": {
                "type": "literal",
                "value": "No expiration date found in that image."
              }
            }
          ]
        },
        {
          "id": "add",
          "kind": "response",
          "service": "demo_catalog.save_entry",
          "timeoutSeconds": 20,
          "mode": "blocking",
          "idempotencyKey": "idempotency_key",
          "exitWhileBusy": "confirm",
          "busyText": {
            "type": "literal",
            "value": "Adding Item"
          },
          "data": [
            {
              "pick": [
                "category",
                "image_url",
                "default_quantity",
                "unit",
                "notes",
                "package_unit",
                "nutriments"
              ],
              "from": {
                "operation": "resolve",
                "path": [
                  "product"
                ]
              }
            },
            {
              "key": "barcode",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "barcode"
                },
                "as": "string",
                "missing": "unavailable"
              }
            },
            {
              "key": "brand",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "brand"
                },
                "as": "string",
                "missing": "unavailable"
              }
            },
            {
              "key": "location",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "location"
                },
                "as": "string",
                "missing": "unavailable"
              }
            },
            {
              "key": "name",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "name"
                },
                "as": "string",
                "missing": "unavailable"
              }
            },
            {
              "key": "quantity",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "quantity"
                },
                "as": "number",
                "missing": "unavailable"
              }
            },
            {
              "key": "expiry_date",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "expiry"
                },
                "as": "string",
                "missing": "unavailable"
              },
              "when": {
                "type": "compare",
                "op": "eq",
                "left": {
                  "type": "read",
                  "from": {
                    "type": "draft",
                    "key": "hasExpiry"
                  },
                  "as": "boolean",
                  "missing": "unavailable"
                },
                "right": {
                  "type": "literal",
                  "value": true
                }
              }
            },
            {
              "key": "expiry_user_set",
              "value": {
                "type": "literal",
                "value": true
              },
              "when": {
                "type": "all",
                "of": [
                  {
                    "type": "compare",
                    "op": "eq",
                    "left": {
                      "type": "read",
                      "from": {
                        "type": "draft",
                        "key": "hasExpiry"
                      },
                      "as": "boolean",
                      "missing": "unavailable"
                    },
                    "right": {
                      "type": "literal",
                      "value": true
                    }
                  },
                  {
                    "type": "exists",
                    "value": {
                      "type": "read",
                      "from": {
                        "type": "draft",
                        "key": "expiry"
                      },
                      "as": "string",
                      "missing": "unavailable"
                    }
                  }
                ]
              }
            },
            {
              "key": "prepared_food",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "prepared"
                },
                "as": "boolean",
                "missing": "unavailable"
              },
              "when": {
                "type": "touched",
                "key": "prepared"
              }
            },
            {
              "key": "product_id",
              "value": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "productId"
                },
                "as": "number",
                "missing": "unavailable"
              }
            }
          ],
          "failWhen": {
            "type": "compare",
            "op": "eq",
            "left": {
              "type": "read",
              "from": {
                "type": "result",
                "operation": "add",
                "path": [
                  "success"
                ]
              },
              "as": "boolean",
              "missing": "unavailable"
            },
            "right": {
              "type": "literal",
              "value": false
            }
          },
          "failureText": {
            "type": "choose",
            "cases": [
              {
                "when": {
                  "type": "exists",
                  "value": {
                    "type": "read",
                    "from": {
                      "type": "result",
                      "operation": "add",
                      "path": [
                        "message"
                      ]
                    },
                    "as": "string",
                    "missing": "unavailable"
                  }
                },
                "then": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "add",
                    "path": [
                      "message"
                    ]
                  },
                  "as": "string",
                  "missing": "unavailable"
                }
              },
              {
                "when": {
                  "type": "exists",
                  "value": {
                    "type": "read",
                    "from": {
                      "type": "result",
                      "operation": "add",
                      "path": [
                        "error"
                      ]
                    },
                    "as": "string",
                    "missing": "unavailable"
                  }
                },
                "then": {
                  "type": "read",
                  "from": {
                    "type": "result",
                    "operation": "add",
                    "path": [
                      "error"
                    ]
                  },
                  "as": "string",
                  "missing": "unavailable"
                }
              }
            ],
            "otherwise": {
              "type": "format",
              "pattern": "Unable to add this item to {loc}.",
              "args": {
                "loc": {
                  "type": "map",
                  "of": {
                    "type": "read",
                    "from": {
                      "type": "draft",
                      "key": "location"
                    },
                    "as": "string",
                    "missing": "unavailable"
                  },
                  "cases": [
                    {
                      "equals": "group_a",
                      "then": {
                        "type": "literal",
                        "value": "Group A"
                      }
                    },
                    {
                      "equals": "group_b",
                      "then": {
                        "type": "literal",
                        "value": "Group B"
                      }
                    },
                    {
                      "equals": "group_c",
                      "then": {
                        "type": "literal",
                        "value": "Group C"
                      }
                    },
                    {
                      "equals": "group_d",
                      "then": {
                        "type": "literal",
                        "value": "Group D"
                      }
                    },
                    {
                      "equals": "group_e",
                      "then": {
                        "type": "literal",
                        "value": "Group E"
                      }
                    },
                    {
                      "equals": "other",
                      "then": {
                        "type": "literal",
                        "value": "Other"
                      }
                    }
                  ],
                  "otherwise": {
                    "type": "literal",
                    "value": "Other"
                  }
                }
              }
            }
          }
        }
      ],
      "submit": {
        "operation": "add",
        "ensure": [
          "prepare"
        ],
        "requires": {
          "type": "exists",
          "value": {
            "type": "read",
            "from": {
              "type": "draft",
              "key": "name"
            },
            "as": "string",
            "missing": "unavailable"
          }
        },
        "requiresText": {
          "type": "format",
          "pattern": "Product name is required before adding to {loc}.",
          "args": {
            "loc": {
              "type": "map",
              "of": {
                "type": "read",
                "from": {
                  "type": "draft",
                  "key": "location"
                },
                "as": "string",
                "missing": "unavailable"
              },
              "cases": [
                {
                  "equals": "group_a",
                  "then": {
                    "type": "literal",
                    "value": "Group A"
                  }
                },
                {
                  "equals": "group_b",
                  "then": {
                    "type": "literal",
                    "value": "Group B"
                  }
                },
                {
                  "equals": "group_c",
                  "then": {
                    "type": "literal",
                    "value": "Group C"
                  }
                },
                {
                  "equals": "group_d",
                  "then": {
                    "type": "literal",
                    "value": "Group D"
                  }
                },
                {
                  "equals": "group_e",
                  "then": {
                    "type": "literal",
                    "value": "Group E"
                  }
                },
                {
                  "equals": "other",
                  "then": {
                    "type": "literal",
                    "value": "Other"
                  }
                }
              ],
              "otherwise": {
                "type": "literal",
                "value": "Other"
              }
            }
          }
        },
        "done": {
          "mode": "confirm",
          "title": {
            "type": "literal",
            "value": "Item Added"
          },
          "message": {
            "type": "format",
            "pattern": "Added to {loc}",
            "args": {
              "loc": {
                "type": "map",
                "of": {
                  "type": "read",
                  "from": {
                    "type": "draft",
                    "key": "location"
                  },
                  "as": "string",
                  "missing": "unavailable"
                },
                "cases": [
                  {
                    "equals": "group_a",
                    "then": {
                      "type": "literal",
                      "value": "Group A"
                    }
                  },
                  {
                    "equals": "group_b",
                    "then": {
                      "type": "literal",
                      "value": "Group B"
                    }
                  },
                  {
                    "equals": "group_c",
                    "then": {
                      "type": "literal",
                      "value": "Group C"
                    }
                  },
                  {
                    "equals": "group_d",
                    "then": {
                      "type": "literal",
                      "value": "Group D"
                    }
                  },
                  {
                    "equals": "group_e",
                    "then": {
                      "type": "literal",
                      "value": "Group E"
                    }
                  },
                  {
                    "equals": "other",
                    "then": {
                      "type": "literal",
                      "value": "Other"
                    }
                  }
                ],
                "otherwise": {
                  "type": "literal",
                  "value": "Other"
                }
              }
            }
          }
        },
        "refresh": [
          {
            "providerId": "records-example-items-group-a"
          },
          {
            "providerId": "records-example-items-all"
          },
          {
            "providerId": "records-example-items-group-b"
          },
          {
            "providerId": "records-example-items-group-c"
          },
          {
            "providerId": "records-example-items-group-d"
          },
          {
            "providerId": "records-example-items-group-e"
          }
        ]
      },
      "unavailableText": "the catalog isn't set up in Home Assistant.",
      "subtitle": {
        "type": "format",
        "pattern": "{title} · Step {n} of {c}",
        "args": {
          "n": {
            "type": "step",
            "part": "number"
          },
          "c": {
            "type": "step",
            "part": "count"
          },
          "title": {
            "type": "map",
            "of": {
              "type": "step",
              "part": "id"
            },
            "cases": [
              {
                "equals": "barcode",
                "then": {
                  "type": "choose",
                  "cases": [
                    {
                      "when": {
                        "type": "compare",
                        "op": "eq",
                        "left": {
                          "type": "read",
                          "from": {
                            "type": "draft",
                            "key": "manual"
                          },
                          "as": "boolean",
                          "missing": "unavailable"
                        },
                        "right": {
                          "type": "literal",
                          "value": true
                        }
                      },
                      "then": {
                        "type": "literal",
                        "value": "Enter Product Name"
                      }
                    }
                  ],
                  "otherwise": {
                    "type": "literal",
                    "value": "Scan Barcode"
                  }
                }
              },
              {
                "equals": "expiry",
                "then": {
                  "type": "literal",
                  "value": "Expiration Date"
                }
              }
            ],
            "otherwise": {
              "type": "literal",
              "value": "Review Item"
            }
          }
        }
      },
      "exit": {
        "whileBusy": "cancel",
        "confirm": {
          "title": "Stop Waiting?",
          "message": "The item may still be added.",
          "confirmLabel": "Stop"
        },
        "withChanges": "confirm"
      }
    }
  },
  "env": {
    "clock": "2026-01-31T12:00:00Z",
    "timeZone": "UTC",
    "responses": {
      "resolve": [
        {
          "after": 0,
          "json": {
            "found": true,
            "product": {
              "id": 42,
              "name": "Tomatoes",
              "brand": "Garden",
              "category": "canned",
              "barcode": "12345",
              "prepared_food": false
            }
          }
        }
      ],
      "prepare": [
        {
          "after": 0,
          "json": {
            "success": true,
            "id": 42,
            "product_fingerprint": "fp-42",
            "prepared_food": false
          }
        }
      ],
      "suggest": [
        {
          "after": 0,
          "json": {
            "success": true,
            "location": "group_a",
            "source": "history_barcode"
          }
        }
      ],
      "readExpiry": [
        {
          "after": 0,
          "json": {
            "success": true,
            "found": true,
            "expiry_date": "2027-01-31"
          }
        }
      ],
      "add": [
        {
          "after": 0,
          "json": {
            "success": true
          }
        }
      ]
    }
  },
  "expected": {
    "events": [
      {
        "detect": "12345"
      },
      {
        "settle": "resolve"
      },
      {
        "settle": "prepare"
      },
      {
        "settle": "suggest"
      },
      {
        "press": "primary"
      },
      {
        "capture": "data:image/jpeg;base64,AAA="
      },
      {
        "settle": "readExpiry"
      },
      {
        "press": "primary"
      },
      {
        "press": "primary"
      },
      {
        "settle": "add"
      }
    ],
    "snapshots": [
      {
        "step": "barcode",
        "draft": {
          "manual": false,
          "quantity": 1,
          "expiryManual": false,
          "hasExpiry": false,
          "prepared": false,
          "location": "group_a",
          "barcode": "12345"
        },
        "touched": [
          "barcode"
        ],
        "ops": {
          "resolve": "running",
          "prepare": "idle",
          "suggest": "idle",
          "readExpiry": "idle",
          "add": "idle"
        },
        "calls": [
          {
            "id": "resolve",
            "service": "demo_catalog.lookup_code",
            "data": {
              "barcode": "12345"
            }
          }
        ],
        "status": null,
        "error": null,
        "busy": true,
        "canSubmit": false,
        "blockingFailureMessage": null,
        "hasUnrecoverableSubmitBlock": false,
        "visibleFields": [
          "name",
          "scanAgain"
        ],
        "done": false
      },
      {
        "step": "barcode",
        "draft": {
          "manual": false,
          "quantity": 1,
          "expiryManual": false,
          "hasExpiry": false,
          "prepared": false,
          "location": "group_a",
          "barcode": "12345",
          "name": "Tomatoes",
          "brand": "Garden",
          "productId": 42
        },
        "touched": [
          "barcode"
        ],
        "ops": {
          "resolve": "succeeded",
          "prepare": "running",
          "suggest": "idle",
          "readExpiry": "idle",
          "add": "idle"
        },
        "calls": [
          {
            "id": "prepare",
            "service": "demo_catalog.prepare_entry",
            "data": {
              "barcode": "12345",
              "category": "canned",
              "brand": "Garden",
              "name": "Tomatoes",
              "product_id": 42
            }
          }
        ],
        "status": {
          "text": "Found Tomatoes.",
          "severity": "info"
        },
        "error": null,
        "busy": false,
        "canSubmit": true,
        "blockingFailureMessage": null,
        "hasUnrecoverableSubmitBlock": false,
        "visibleFields": [
          "name",
          "scanAgain"
        ],
        "done": false
      },
      {
        "step": "barcode",
        "draft": {
          "manual": false,
          "quantity": 1,
          "expiryManual": false,
          "hasExpiry": false,
          "prepared": false,
          "location": "group_a",
          "barcode": "12345",
          "name": "Tomatoes",
          "brand": "Garden",
          "productId": 42
        },
        "touched": [
          "barcode"
        ],
        "ops": {
          "resolve": "succeeded",
          "prepare": "succeeded",
          "suggest": "running",
          "readExpiry": "idle",
          "add": "idle"
        },
        "calls": [
          {
            "id": "suggest",
            "service": "demo_catalog.suggest_group",
            "data": {
              "mode": "barcode",
              "name": "Tomatoes",
              "barcode": "12345",
              "category": "canned",
              "product_id": 42,
              "product_fingerprint": "fp-42"
            }
          }
        ],
        "status": {
          "text": "Found Tomatoes.",
          "severity": "info"
        },
        "error": null,
        "busy": false,
        "canSubmit": true,
        "blockingFailureMessage": null,
        "hasUnrecoverableSubmitBlock": false,
        "visibleFields": [
          "name",
          "scanAgain"
        ],
        "done": false
      },
      {
        "step": "barcode",
        "draft": {
          "manual": false,
          "quantity": 1,
          "expiryManual": false,
          "hasExpiry": false,
          "prepared": false,
          "location": "group_a",
          "barcode": "12345",
          "name": "Tomatoes",
          "brand": "Garden",
          "productId": 42
        },
        "touched": [
          "barcode"
        ],
        "ops": {
          "resolve": "succeeded",
          "prepare": "succeeded",
          "suggest": "succeeded",
          "readExpiry": "idle",
          "add": "idle"
        },
        "calls": [],
        "status": {
          "text": "Found Tomatoes.",
          "severity": "info"
        },
        "error": null,
        "busy": false,
        "canSubmit": true,
        "blockingFailureMessage": null,
        "hasUnrecoverableSubmitBlock": false,
        "visibleFields": [
          "name",
          "scanAgain"
        ],
        "done": false
      },
      {
        "step": "expiry",
        "draft": {
          "manual": false,
          "quantity": 1,
          "expiryManual": false,
          "hasExpiry": false,
          "prepared": false,
          "location": "group_a",
          "barcode": "12345",
          "name": "Tomatoes",
          "brand": "Garden",
          "productId": 42
        },
        "touched": [
          "barcode"
        ],
        "ops": {
          "resolve": "succeeded",
          "prepare": "succeeded",
          "suggest": "succeeded",
          "readExpiry": "idle",
          "add": "idle"
        },
        "calls": [],
        "status": null,
        "error": null,
        "busy": false,
        "canSubmit": true,
        "blockingFailureMessage": null,
        "hasUnrecoverableSubmitBlock": false,
        "visibleFields": [
          "photo",
          "manualDate"
        ],
        "done": false
      },
      {
        "step": "expiry",
        "draft": {
          "manual": false,
          "quantity": 1,
          "expiryManual": false,
          "hasExpiry": false,
          "prepared": false,
          "location": "group_a",
          "barcode": "12345",
          "name": "Tomatoes",
          "brand": "Garden",
          "productId": 42
        },
        "touched": [
          "barcode"
        ],
        "ops": {
          "resolve": "succeeded",
          "prepare": "succeeded",
          "suggest": "succeeded",
          "readExpiry": "running",
          "add": "idle"
        },
        "calls": [
          {
            "id": "readExpiry",
            "service": "demo_catalog.read_date_image",
            "data": {
              "image": "data:image/jpeg;base64,AAA="
            }
          }
        ],
        "status": null,
        "error": null,
        "busy": true,
        "canSubmit": false,
        "blockingFailureMessage": null,
        "hasUnrecoverableSubmitBlock": false,
        "visibleFields": [
          "photo",
          "manualDate"
        ],
        "done": false
      },
      {
        "step": "expiry",
        "draft": {
          "manual": false,
          "quantity": 1,
          "expiryManual": false,
          "hasExpiry": true,
          "prepared": false,
          "location": "group_a",
          "barcode": "12345",
          "name": "Tomatoes",
          "brand": "Garden",
          "productId": 42,
          "expiry": "2027-01-31"
        },
        "touched": [
          "barcode"
        ],
        "ops": {
          "resolve": "succeeded",
          "prepare": "succeeded",
          "suggest": "succeeded",
          "readExpiry": "succeeded",
          "add": "idle"
        },
        "calls": [],
        "status": {
          "text": "Expiration date read: 2027-01-31.",
          "severity": "info"
        },
        "error": null,
        "busy": false,
        "canSubmit": true,
        "blockingFailureMessage": null,
        "hasUnrecoverableSubmitBlock": false,
        "visibleFields": [
          "hasExpiry",
          "expiry",
          "readAgain",
          "expiryQuick"
        ],
        "done": false
      },
      {
        "step": "review",
        "draft": {
          "manual": false,
          "quantity": 1,
          "expiryManual": false,
          "hasExpiry": true,
          "prepared": false,
          "location": "group_a",
          "barcode": "12345",
          "name": "Tomatoes",
          "brand": "Garden",
          "productId": 42,
          "expiry": "2027-01-31"
        },
        "touched": [
          "barcode"
        ],
        "ops": {
          "resolve": "succeeded",
          "prepare": "succeeded",
          "suggest": "succeeded",
          "readExpiry": "succeeded",
          "add": "idle"
        },
        "calls": [],
        "status": null,
        "error": null,
        "busy": false,
        "canSubmit": true,
        "blockingFailureMessage": null,
        "hasUnrecoverableSubmitBlock": false,
        "visibleFields": [
          "name",
          "quantity",
          "location",
          "hasExpiry",
          "expiry",
          "prepared"
        ],
        "done": false
      },
      {
        "step": "review",
        "draft": {
          "manual": false,
          "quantity": 1,
          "expiryManual": false,
          "hasExpiry": true,
          "prepared": false,
          "location": "group_a",
          "barcode": "12345",
          "name": "Tomatoes",
          "brand": "Garden",
          "productId": 42,
          "expiry": "2027-01-31"
        },
        "touched": [
          "barcode"
        ],
        "ops": {
          "resolve": "succeeded",
          "prepare": "succeeded",
          "suggest": "succeeded",
          "readExpiry": "succeeded",
          "add": "running"
        },
        "calls": [
          {
            "id": "add",
            "service": "demo_catalog.save_entry",
            "data": {
              "category": "canned",
              "barcode": "12345",
              "brand": "Garden",
              "location": "group_a",
              "name": "Tomatoes",
              "quantity": 1,
              "expiry_date": "2027-01-31",
              "expiry_user_set": true,
              "product_id": 42,
              "idempotency_key": "<uuid:1>"
            }
          }
        ],
        "status": null,
        "error": null,
        "busy": true,
        "canSubmit": false,
        "blockingFailureMessage": null,
        "hasUnrecoverableSubmitBlock": false,
        "visibleFields": [
          "name",
          "quantity",
          "location",
          "hasExpiry",
          "expiry",
          "prepared"
        ],
        "done": false
      },
      {
        "step": "review",
        "draft": {
          "manual": false,
          "quantity": 1,
          "expiryManual": false,
          "hasExpiry": true,
          "prepared": false,
          "location": "group_a",
          "barcode": "12345",
          "name": "Tomatoes",
          "brand": "Garden",
          "productId": 42,
          "expiry": "2027-01-31"
        },
        "touched": [
          "barcode"
        ],
        "ops": {
          "resolve": "succeeded",
          "prepare": "succeeded",
          "suggest": "succeeded",
          "readExpiry": "succeeded",
          "add": "succeeded"
        },
        "calls": [],
        "status": null,
        "error": null,
        "busy": false,
        "canSubmit": true,
        "blockingFailureMessage": null,
        "hasUnrecoverableSubmitBlock": false,
        "visibleFields": [
          "name",
          "quantity",
          "location",
          "hasExpiry",
          "expiry",
          "prepared"
        ],
        "done": true
      }
    ]
  }
}

"""#.utf8)
}
#endif
