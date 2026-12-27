import os
import sys
from collections.abc import Sequence
from pathlib import Path

from tag_data_privacy.audit import CombinedAuditSink, ObserveAuditSink, StderrAuditSink
from tag_data_privacy.domain.config import load_config
from tag_data_privacy.domain.errors import Denied
from tag_data_privacy.domain.ports import AuditSink
from tag_data_privacy.server import build_server
from tag_data_privacy.service import Service


def main(args: Sequence[str] | None = None) -> int:
    arguments = list(sys.argv[1:] if args is None else args)
    if arguments and arguments != ["--env-names"]:
        return 2
    config_path = os.environ.get("TAG_DP_CONFIG")
    if arguments:
        if not config_path:
            return 2
        try:
            config = load_config(config_path)
        except Denied:
            return 2
        names = {
            name
            for source in config.data_sources.values()
            for name in (source.connection_string_env, source.path_env)
            if name is not None
        }
        for name in sorted(names):
            print(name)
        return 0

    resolved_path = None
    try:
        resolved_path = Path(config_path).resolve() if config_path else None
        config = load_config(resolved_path) if resolved_path else None
    except (Denied, OSError, RuntimeError):
        config = None
    config_dir = resolved_path.parent if resolved_path else None
    sinks: list[AuditSink] = [StderrAuditSink()]
    # The installer puts the configuration in <profile>/tag-data-privacy.
    if config_dir is not None and config_dir.name == "tag-data-privacy":
        sinks.append(ObserveAuditSink(config_dir.parent))
    server = build_server(Service(config, CombinedAuditSink(sinks), config_dir=config_dir))
    server.run("stdio")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
