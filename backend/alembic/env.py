import asyncio
from logging.config import fileConfig

from alembic import context
from alembic.script import ScriptDirectory
from sqlalchemy import pool
from sqlalchemy.ext.asyncio import async_engine_from_config

from app.core.config import get_settings
from app.db.base import Base
from app.db.ddl import starter_catalog_v1
from app.db.ingredient_identity import register_alembic_validator, validate_identity_ddl
import app.models  # noqa: F401

config = context.config

if config.config_file_name is not None:
    fileConfig(config.config_file_name, disable_existing_loggers=False)

settings = get_settings()
config.set_main_option("sqlalchemy.url", settings.database_url)

target_metadata = Base.metadata
register_alembic_validator()


def run_migrations_offline() -> None:
    url = settings.database_url

    context.configure(
        url=url,
        target_metadata=target_metadata,
        literal_binds=True,
        dialect_opts={"paramstyle": "named"},
        compare_type=True,
    )

    with context.begin_transaction():
        context.run_migrations()


def do_run_migrations(connection) -> None:
    context.configure(
        connection=connection,
        target_metadata=target_metadata,
        compare_type=True,
    )

    with context.begin_transaction():
        context.run_migrations()

        # Even a no-op online `upgrade head` must reject altered v1 helpers.
        # Offline generation cannot inspect the target; its executable DDL
        # performs its own checks when run against the parent schema.
        script = ScriptDirectory.from_config(config)
        migration = context.get_context()
        installed = {
            revision.revision
            for head in migration.get_current_heads()
            for revision in script.iterate_revisions(head, "base")
        }
        if "b205c8d15a01" in installed:
            validate_identity_ddl(connection)
        # Recheck even a no-op upgrade. Keep schema inspection (check/current)
        # usable when a column required by the data query is itself missing.
        if "destination_rev" in migration.opts and "11efc3fcef2a" in installed:
            connection.exec_driver_sql(starter_catalog_v1.validation_sql())


async def run_async_migrations() -> None:
    connectable = async_engine_from_config(
        config.get_section(config.config_ini_section, {}),
        prefix="sqlalchemy.",
        poolclass=pool.NullPool,
        connect_args={
            "server_settings": {
                "lock_timeout": "5s",
                "statement_timeout": "60s",
            },
        },
    )

    async with connectable.connect() as connection:
        await connection.run_sync(do_run_migrations)

    await connectable.dispose()


def run_migrations_online() -> None:
    asyncio.run(run_async_migrations())


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()
