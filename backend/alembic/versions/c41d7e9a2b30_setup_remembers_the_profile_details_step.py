"""setup remembers the profile-details step

Adds users.setup_details_done.

WHY IT IS THE ONLY SETUP STEP WITH A FLAG OF ITS OWN. A user who closes the
app part way through setup has to come back to the step they left, and every
other step can be read off the row: the Instagram handle is a column, photos
are rows (and has_photos), the age step is done once birthday is set, and the
last page writes has_finished_set_up. The profile-details step leaves nothing,
because every one of its fourteen questions is optional - walking past all of
them and never arriving look identical. Without this, a user who quit on that
screen was sent back to the age step and walked through it again.

BACKFILLED FROM has_finished_set_up. The column defaults to false, which is
right for an account still in setup and wrong for one that finished long
before this step existed: those accounts never see setup again, but the value
would otherwise sit there asserting they had not done a step they could not
have been shown. Finished means past it.

NOT NULL WITH A SERVER DEFAULT, so create_user needs no change - a new row is
simply not past the step yet.

Revision ID: c41d7e9a2b30
Revises: e7a91c40b2d5
Create Date: 2026-11-29 18:40:12.000000

"""
from typing import Sequence, Union

from alembic import op
import sqlalchemy as sa


revision: str = 'c41d7e9a2b30'
down_revision: Union[str, Sequence[str], None] = 'e7a91c40b2d5'
branch_labels: Union[str, Sequence[str], None] = None
depends_on: Union[str, Sequence[str], None] = None


def upgrade() -> None:
    op.add_column(
        'users',
        sa.Column('setup_details_done', sa.Boolean(),
                  nullable=False, server_default=sa.text('false')),
    )
    op.execute("UPDATE users SET setup_details_done = has_finished_set_up")


def downgrade() -> None:
    op.drop_column('users', 'setup_details_done')
