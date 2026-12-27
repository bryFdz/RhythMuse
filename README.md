# RhythMuse

Reproductor de música local para iOS 16 o posterior, escrito en SwiftUI. Su diseño se basa en
[Mochy Music](https://github.com/realidkroo/Mochy-Music). No está afiliado a ese proyecto.

## Funciones
- Inicio, búsqueda, biblioteca, favoritos, listas e historial
- Cinco estilos de reproductor: Flagship, Clásico, Tocadiscos, Póster y Letra
- Letras sincronizadas (archivo `.lrc`, incrustadas o descargadas de [LRCLIB](https://lrclib.net))
- Cola editable, fundido entre canciones y temporizador
- Ecualizador de 10 bandas, graves, envolvente, velocidad y tono
- Controles en la pantalla de bloqueo

## Instalación
1. Abre la pestaña **Actions** y entra en la última ejecución correcta de **Compilar IPA**.
2. En **Artifacts**, descarga `RhythMuse-ipa` y extrae el zip.
3. Instala `RhythMuse.ipa` con SideStore.

Para actualizar, instala encima sin borrar la app: al borrarla se elimina la música copiada dentro.

## Añadir música
Usa el botón **+** en Biblioteca, o copia archivos en Archivos > En mi iPhone > RhythMuse.

Formatos: mp3, m4a, aac, flac, wav, aiff y caf. No admite ogg ni opus.

Para añadir letras, pon un archivo `.lrc` con el mismo nombre junto a la canción.

## Estructura
| Ruta | Contenido |
|---|---|
| `Sources/App.swift`, `Shell.swift` | Arranque, navegación y mini reproductor |
| `Sources/Home.swift`, `Browse.swift`, `Collection.swift`, `Settings.swift` | Pantallas |
| `Sources/NowPlaying.swift` | Reproductor y sus estilos |
| `Sources/Player.swift` | Motor de audio |
| `Sources/Library.swift`, `Models.swift` | Biblioteca y datos |
| `Sources/Lyrics.swift` | Letras |
| `Sources/Components.swift`, `Theme.swift` | Elementos visuales compartidos |
| `Resources/` | Icono, fuentes y licencias |
| `project.yml` | Definición del proyecto ([XcodeGen](https://github.com/yonaskolb/XcodeGen)) |

## Compilar en un Mac
```sh
brew install xcodegen
xcodegen generate
open RhythMuse.xcodeproj
```

## Contribuir
Haz un fork, crea una rama y abre un pull request. Cada cambio se compila automáticamente.
No subas contraseñas, claves ni música.

## Licencia
[GPL-3.0](LICENSE). Fuente Inter bajo [SIL OFL 1.1](Resources/OFL-Inter.txt).
