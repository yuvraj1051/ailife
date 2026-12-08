Reference implementations of the three trickiest algorithms, written in Python so they
could be fuzz-tested without Godot. The GDScript versions in `scripts/` are line-by-line ports:

| Python mirror            | GDScript port                                              |
|--------------------------|------------------------------------------------------------|
| `tag_parser_proto.py`    | `scripts/core/tag_parser.gd`                               |
| `http_proto.py`          | `scripts/llm/http_response_parser.gd`, `sse_parser.gd`     |
| `spring_sim.py`          | `scripts/avatar/simple_spring_bones.gd` (solver math)      |

Run each with `python3 <file>`; they exit 0 when everything passes.
The real GDScript tests are in `tests/run_tests.gd` (run inside Godot).
