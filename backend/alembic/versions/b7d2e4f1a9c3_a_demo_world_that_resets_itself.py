"""a demo world that resets itself

Adds users.is_demo and the demo_snapshots table.

WHY. The app is shown to recruiters through one shared demo login. Whatever a
visitor does - swipe, match, report, edit the profile, upload photos - has to
be gone for the next one, so the account is put back to a saved snapshot each
time somebody signs in to it (demo_world.py). is_demo keeps that world apart
from real users in both directions, so resetting it never touches anybody
real.

NOT NULL WITH A SERVER DEFAULT: every existing row is a real user.

Revision ID: b7d2e4f1a9c3
Revises: c41d7e9a2b30
Create Date: 2026-11-30 16:10:00.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa
from sqlalchemy.dialects import postgresql


revision: str = 'b7d2e4f1a9c3'
down_revision: Union[str, Sequence[str], None] = 'c41d7e9a2b30'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column(
        'users',
        sa.Column('is_demo', sa.Boolean(),
                  nullable=False, server_default=sa.text('false')),
    )
    op.create_table(
        'demo_snapshots',
        sa.Column('id', sa.Integer(), primary_key=True, nullable=False),
        sa.Column('user_id', sa.Integer(),
                  sa.ForeignKey('users.id', ondelete='CASCADE'),
                  nullable=False, unique=True),
        sa.Column('data', postgresql.JSONB(), nullable=False),
        sa.Column('reset_at', sa.TIMESTAMP(timezone=True), nullable=True),
    )


def downgrade() -> None:
    op.drop_table('demo_snapshots')
    op.drop_column('users', 'is_demo')
