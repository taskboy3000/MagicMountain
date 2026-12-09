package MagicMountain::Model::SeasonRecord;
use Mojo::Base 'MagicMountain::Model', '-signatures';

has columns => sub ($self) {
    my $cols = $self->defaultColumns;
    return [ @$cols, qw(
        season_id player_id
        final_score final_scrap rank
        faction_standing_snapshot skills_snapshot
        story_highlights
    )];
};

# Recap view-model building lives in MagicMountain::Service::SeasonRecap
# (P2.4 — a model must not assemble narrative sections or generate random
# content). This model stays a write-once archive record.

1;