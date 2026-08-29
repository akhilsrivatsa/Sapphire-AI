A bare-bones Dart web app.

Uses [`package:web`](https://pub.dev/packages/web)
to interop with JS and the DOM.

## Running and building

To run the app,
activate and use [`package:webdev`](https://dart.dev/tools/webdev):

```
dart pub global activate webdev
webdev serve
```

The local agent-context UI can be opened without authentication or network data at:

```
http://127.0.0.1:8080/?demo=agent-context
```

A real public GitHub PR can be loaded locally without starting OAuth by adding
`preview=1`. Review decisions remain in memory in this mode:

```
http://127.0.0.1:8080/?owner=akhilsrivatsa&repo=diffstate&pr=1&preview=1
```

To build a production version ready for deployment,
use the `webdev build` command:

```
webdev build
```

To learn how to interop with web APIs and other JS libraries,
check out https://dart.dev/interop/js-interop.
