from logging.config import fileConfig

from sqlalchemy import engine_from_config
from sqlalchemy import pool

from alembic import context

from database.database import Base, SQLALCHEMY_DATABASE_URL
# NOT unused: importing the module is what registers every table on
# Base.metadata. Without it autogenerate sees an empty schema and proposes
# dropping all of your tables.
from database import models  # noqa: F401

# this is the Alembic Config object, which provides
# access to the values within the .ini file in use.
config = context.config

# Interpret the config file for Python logging.
# This line sets up loggers basically.
#
# disable_existing_loggers=False IS NOT COSMETIC, and the default cost us a
# test. fileConfig defaults to True, which sets disabled=True on every logger
# that already exists and is not named in alembic.ini - and alembic.ini names
# root, sqlalchemy and alembic. The application's own logger, "foitifinder",
# is therefore switched OFF the moment a migration runs in a process that had
# already imported app_logging.
#
# WHERE THAT SHOWED UP was the test suite: conftest runs the real migrations
# to build the test database, so every later assertion about a logged warning
# saw an empty log. Worse than failing, a test asserting the log is EMPTY
# passed for the wrong reason.
#
# Harmless in production only by luck - migrations are run as their own
# command there, so the app process never imports this file - and that is a
# thin thing to rely on.
if config.config_file_name is not None:
    fileConfig(config.config_file_name, disable_existing_loggers=False)

# The URL is read from DATABASE_URL via database.py (which calls load_dotenv)
# rather than hardcoded in alembic.ini - that file is committed, the password
# must not be.
config.set_main_option('sqlalchemy.url', SQLALCHEMY_DATABASE_URL)

# what autogenerate compares the live database against
target_metadata = Base.metadata

# other values from the config, defined by the needs of env.py,
# can be acquired:
# my_important_option = config.get_main_option("my_important_option")
# ... etc.


def run_migrations_offline() -> None:
    """Run migrations in 'offline' mode.

    This configures the context with just a URL
    and not an Engine, though an Engine is acceptable
    here as well.  By skipping the Engine creation
    we don't even need a DBAPI to be available.

    Calls to context.execute() here emit the given string to the
    script output.

    """
    url = config.get_main_option("sqlalchemy.url")
    context.configure(
        url=url,
        target_metadata=target_metadata,
        literal_binds=True,
        dialect_opts={"paramstyle": "named"},
    )

    with context.begin_transaction():
        context.run_migrations()


def run_migrations_online() -> None:
    """Run migrations in 'online' mode.

    In this scenario we need to create an Engine
    and associate a connection with the context.

    """
    connectable = engine_from_config(
        config.get_section(config.config_ini_section, {}),
        prefix="sqlalchemy.",
        poolclass=pool.NullPool,
    )

    with connectable.connect() as connection:
        context.configure(
            connection=connection, target_metadata=target_metadata
        )

        with context.begin_transaction():
            context.run_migrations()


if context.is_offline_mode():
    run_migrations_offline()
else:
    run_migrations_online()
