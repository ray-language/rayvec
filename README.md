# rayvec

Un servicio de búsqueda de documentos por significado y por palabras, escrito en
[raylang](https://github.com/ray-language/raylang). Cada colección tiene un índice **HNSW** sobre
los embeddings y un índice **BM25** sobre el texto, y la búsqueda híbrida los funde: lo que se
parece en significado y lo que contiene la palabra exacta (un código de error, un nombre).

```
$ rayvec serve
rayvec 0.1.0: http://127.0.0.1:9600, data in data, embedder hash (256)

$ rayvec ingest apps findings/README.md IDEAS-APPS.md
102 piece(s) from 2 file(s) into apps

$ rayvec search apps "cómo se marca un hallazgo al re-medir" --k 2
1. [findings/README.md#0] (meaning #2, words #1) {"heading":"Hallazgos del ecosistema raylang — convención","line":1,"path":"findings/README.md"}
# Hallazgos del ecosistema raylang — convención  Aquí se anota lo que un proyecto encuentra…

2. [findings/README.md#3] (meaning #1, words #4) {"heading":"Estructura","line":30,"path":"findings/README.md"}
## Estructura  - `open/<app>-<versión>.md` — una **campaña** (quien mide + la versión…
```

Cada resultado dice en qué puesto lo encontró cada lista: solo por palabras es que contiene el
término; solo por significado, que habla de lo mismo con otras palabras. Y trae su `similarity`,
el coseno entre la consulta y el documento (1 la misma dirección, cerca de 0 sin relación): el
puesto es relativo, el primero puede no tener nada que ver; la similitud es absoluta y sirve para
poner un umbral.

```
rayvec serve [--config rayvec.toml]
rayvec ingest COLLECTION PATH... [--max-chars 1200]
rayvec search COLLECTION QUERY [--k 5] [--mode hybrid|vector|text]
rayvec collections
rayvec mcp
rayvec bench [--n 20000] [--dim 64] [--queries 200] [--k 10] [--m 16] [--ef 64] [--clusters C]
--api URL (RAYVEC_API, por defecto http://127.0.0.1:9600), --token T (RAYVEC_TOKEN)
```

## Cómo

- **Embeddings.** `openai`: cualquier servidor con `POST /embeddings` (OpenAI, Ollama,
  llama.cpp, vLLM, Voyage), en lotes, con la clave de una variable de entorno. `hash`: sin modelo
  ni red, cada palabra y cada par de palabras vecinas caen (CRC-32) en uno de `dim` cubos con
  signo. No sabe de significado, solo de palabras compartidas, pero es determinista e instantáneo:
  sirve para los tests, para probar sin modelo y como búsqueda aproximada por vocabulario. Una
  colección recuerda qué embedder la llenó y rechaza otro.
- **HNSW** (`src/hnsw.ray`): grafo por capas, `m` enlaces por nodo (el doble en la capa 0), la
  heurística de vecinos del artículo, `ef` de construcción y de búsqueda. Un documento borrado
  queda como paso en el grafo y fuera de los resultados; al arrancar el grafo se reconstruye sin
  ellos. Con un filtro de metadatos la búsqueda por vector es exacta sobre lo que pasa el filtro.
- **BM25** (`src/bm25.ray`): letras y dígitos en minúsculas, con los acentos latinos plegados
  (canción = cancion); `k1` 1,2, `b` 0,75; sin raíces.
- **Fusión** por rango recíproco: cada lista da `1/(60 + puesto)`.
- **Almacén** (`src/store.ray`): un actor dueño de las colecciones. Cada cambio va antes a
  `data/<colección>/log.jsonl` (una línea JSON por alta o baja, con el vector), sincronizado por
  lote. Al arrancar se reproduce el log; una línea cortada por un fallo a mitad de escritura se
  descarta, y el log se reescribe (archivo temporal + rename) cuando es sobre todo historia.
- **Troceado** (`src/chunk.ray`): párrafos unidos hasta `--max-chars`; un título de Markdown
  empieza siempre un trozo nuevo y viaja con él. `ingest` guarda `{path, line, heading}` y usa
  `RUTA#N` como id, así que volver a ingerir un archivo lo reemplaza (si encoge, los trozos de más
  se quedan: hay que borrarlos).

## API

```
GET    /v1/collections                      {collections: [{name, docs, dim, embedder}]}
POST   /v1/collections/C/docs               {docs: [{id?, text, meta?}]}  → {added, ids}
GET    /v1/collections/C/docs/ID            {id, text, meta}
DELETE /v1/collections/C/docs/ID            {deleted}
POST   /v1/collections/C/search             {query, k?, mode?, filter?}  → {hits: [{id, score, vector_rank, text_rank, similarity?, text, meta}]}
DELETE /v1/collections/C                    {dropped}
```

Un documento sin id recibe un UUIDv7; el mismo id reemplaza. `filter` es un objeto de metadatos
que tienen que coincidir. `similarity` falta en el modo `text`, que no calcula embeddings. Con `server.token`, todo pide `Authorization: Bearer`; sin él, solo se
escucha en loopback.

## MCP

`rayvec mcp` es un servidor [MCP](https://modelcontextprotocol.io) por stdio sobre el API:

| Herramienta | Qué hace |
|---|---|
| `list_collections` (lectura) | colecciones, documentos, dimensión, embedder |
| `search` (lectura) | híbrida, por vector o por texto, con filtro; cada resultado con sus puestos, metadatos y texto |
| `get_document` (lectura) | un documento entero |
| `add_documents` (escritura reversible) | añade o reemplaza; la colección se crea al usarla |
| `delete_document` | borra uno; no se deshace, así que un agente pregunta antes |

## Rendimiento

`make bench`, nativo, Apple Silicon, 20 000 vectores de 64 dimensiones, `m` 16, 200 consultas, k 10:

| Datos | ef | Construcción | Fuerza bruta | HNSW | recall@10 |
|---|---:|---:|---:|---:|---:|
| uniformes (el peor caso) | 64 | 1 528 altas/s | 904 consultas/s | 4 000 consultas/s | 0,756 |
| uniformes | 128 | | | 2 531 consultas/s | 0,91 |
| en 200 grupos (como los embeddings) | 64 | 2 439 altas/s | 884 consultas/s | 11 111 consultas/s | 1,0 |

En 600 vectores de 16 dimensiones (el test) el recall@10 es 1,0. `ingest` de dos documentos
(102 trozos) con el embedder `hash`: 58 ms.

## Uso

```bash
make build         # ./rayvec, nativo (--no-stubs)
make test          # 9 tests en la VM
make test-native   # los mismos, compilados
make bench         # recall y velocidad contra fuerza bruta
```

```
src/vector.ray    normalizar, distancia coseno
src/heap.ray      montículo de (distancia, id), mínimo o máximo (std no tiene uno, #607)
src/hnsw.ray      el índice de vectores
src/bm25.ray      el índice de texto
src/embed.ray     hash y openai (/embeddings; llm no tiene embeddings, #608)
src/chunk.ray     el troceado de archivos
src/store.ray     colecciones, log, búsqueda híbrida y filtros, en un actor
src/api.ray       el API (JSON)
src/server.ray    almacén + API sobre un listener
src/client.ray    cliente del API
src/mcpserver.ray el servidor MCP
src/main.ray      la línea de órdenes
```

## Estado

| Qué | Estado |
|---|---|
| HNSW (recall contra fuerza bruta, borrados), montículos, BM25, troceado | ✅ VM y nativo |
| Almacén: híbrida, vector, texto, filtros, reemplazo, borrado, reinicio con una línea cortada, embedder distinto | ✅ |
| API con token, MCP sobre el API, embedder `openai` contra un servidor de `/embeddings` (lotes, respuestas desordenadas, error 500) | ✅ |
| Con un modelo de embeddings de verdad | **sin probar**: en esta máquina no hay clave ni Ollama |

9 tests en VM y nativo (raylang 1.27.134; net 0.18.3, mcp 0.3.2).

## Hallazgos de dogfood

`findings/open/rayvec-1.27.134.md` de las ray-apps:

1. **#607 [E]** std no tiene montículo ni cola de prioridad.
2. **#608 [E]** `llm` no tiene embeddings.
