package MagicMountain::Service::SeasonRecap;
use Mojo::Base '-base', '-signatures';

# Builds the recap view model for an archived season record (P2.4 — this
# logic used to live in Model::SeasonRecord::build_season_report; a model
# must not assemble narrative sections or generate random content).
#
# Read-only: reads the record's snapshot columns and the faction
# definitions, returns ($sections, $standing_rows) for
# Controller::Season::recap. The faction_event section is generated at
# recap time (1-2 random alliance/war/frustration/merger/stalemate
# stories); persisting those into story_highlights at finalization would
# make the recap fully deterministic — a candidate for future work.
#
# The optional logger coderef records one transcript event per rendered
# section (the caller wires it to app->log_event).

has app => sub { die "app is required" };

sub build_report ($self, $record, %params) {
    my $factions = $params{factions} // [];
    my $logger   = $params{logger};

    my $rank = $record->getCol('rank') // 0;
    my $standing = $record->getCol('faction_standing_snapshot') // {};
    my $highlights = $record->getCol('story_highlights') // {};

    my $sections = [];
    my $standingRows = [];

    my $factionNameFromId = sub ($id) {
        return $id if !$id || !@$factions;
        for my $faction (@$factions) {
            if ($faction->{id} eq $id) { 
                return $faction->{name};
            }
        }
        return $id;
    };

    my $factionIconFromId = sub ($id) {
        return if !$id || !@$factions;
        for my $faction (@$factions) {
            if ($faction->{id} eq $id) { 
                # this *really* should use a viewer helper rather than use hardcoded paths
                return 'images/' . $faction->{icon};
            }
        }
        return;
    };

    push @$sections, { id => 'header', data => {} };

    my $tfi = $highlights->{top_faction_influence} // 0;
    if ($tfi > 0) {
        my $top_faction = $factionNameFromId->($highlights->{top_faction});
        my $variant = 'dominated';
        if (defined $logger) {
            $logger->({ type => 'report_section', section => 'market', variant => $variant });
        }
        push @$sections, {
            id      => 'market',
            variant => $variant,
            data    => {
                top_faction => $top_faction,
                influence   => $tfi,
                competing   => $highlights->{factions_competing} // 0,
            },
        };

        my @faction_ids = map { $_->{id} } @$factions;
        my @pool = grep { $_ ne ($highlights->{top_faction} // '') } @faction_ids;
        my $event_count = 1 + int(rand(2)); # Why is this random?
        my @event_types = qw(alliance war frustration merger stalemate);
        for my $ei (1 .. $event_count) {
            next if @pool < 2;
            my @shuffled = sort { rand() <=> rand() } @pool;
            my $evt = $event_types[int(rand(@event_types))];
            if (defined $logger) {
                $logger->({ type => 'report_section', section => 'faction_event', variant => $evt });
            }
            push @$sections, {
                id      => 'faction_event',
                variant => $evt,
                data    => {
                    faction_a => $factionNameFromId->($shuffled[0]),
                    faction_b => $factionNameFromId->($shuffled[1]),
                },
            };
        }
    } else {
        if (defined $logger) {
            $logger->({ type => 'report_section', section => 'market', variant => 'fragmented' });
        }
        push @$sections, {
            id      => 'market',
            variant => 'fragmented',
            data    => {
                # Complete data contract: market.html.ep references
                # top_faction/influence/competing regardless of variant, and
                # Mojo::Template only declares lexicals for keys present at
                # include time — a partial hash is a strict-mode compile
                # error (500). Dominated variant carries the same keys.
                top_faction => '',
                influence   => $tfi,
                competing   => $highlights->{factions_competing} // 0,
            },
        };
    }

    my @standing_parts;
    for my $fid (sort { ($standing->{$b} // 0) <=> ($standing->{$a} // 0) } keys %$standing) {
        push @standing_parts, sprintf("%s (+%d)", $factionNameFromId->($fid), $standing->{$fid});
    }

    if (@standing_parts) {
        my $count = scalar @standing_parts;
        my $total_sales = $highlights->{total_sales} // 0;
        my $variant = $total_sales >= 5 ? 'significant' : ($total_sales >= 1 ? 'moderate' : 'minimal');
        if (defined $logger) {
            $logger->({ type => 'report_section', section => 'agent_impact', variant => $variant });
        }
        push @$sections, {
            id      => 'agent_impact',
            variant => $variant,
            data    => {
                standing_summary => join(', ', @standing_parts),
                standing_count   => $count,
            },
        };
    }

    # Rank band relative to the players who actually competed (P1.2 — was
    # hardcoded 5, wrong for any other player count). SeasonFinalizer records
    # players_competing in story_highlights; records finalized before the fix
    # fall back to counting this season's archived records (one per player).
    my $seasonPlayers = $highlights->{players_competing}
        || $self->_archived_player_count($record->getCol('season_id'));
    my $rank_var = $rank <= 1 ? 'top' : ($rank <= $seasonPlayers ? 'mid' : 'low');
    if (defined $logger) {
        $logger->({ type => 'report_section', section => 'rank', variant => $rank_var });
    }
    push @$sections, {
        id      => 'rank',
        variant => $rank_var,
        data    => { rank => $rank },
    };

    my $total_sales = $highlights->{total_sales} // 0;
    if ($total_sales > 0) {
        if (defined $logger) {
            $logger->({ type => 'report_section', section => 'total_sales' });
        }
        push @$sections, { id => 'total_sales', data => { count => $total_sales } };
    }

    my $best_value = $highlights->{top_sale_value} // 0;
    if ($best_value > 0) {
        if (defined $logger) {
            $logger->({ type => 'report_section', section => 'best_sale' });
        }
        push @$sections, {
            id   => 'best_sale',
            data => {
                value   => $best_value,
                faction => $factionNameFromId->($highlights->{top_sale_faction}),
            },
        };
    }

    my $evolved = $highlights->{evolved_artifacts_sold} // 0;
    if ($evolved > 0) {
        if (defined $logger) {
            $logger->({ type => 'report_section', section => 'evolved_artifacts' });
        }
        push @$sections, { id => 'evolved_artifacts', data => { count => $evolved } };
    }

    my $clearance = $highlights->{clearance_bonus} // 0;
    if ($clearance > 0) {
        if (defined $logger) {
            $logger->({ type => 'report_section', section => 'clearance' });
        }
        push @$sections, { id => 'clearance', data => { bonus => $clearance } };
    }

    push @$sections, { id => 'closing', data => {} };

    for my $factionId (sort keys %$standing) {
        push @$standingRows, {
            id => $factionId,
            name => $factionNameFromId->($factionId),
            icon => $factionIconFromId->($factionId),
            value => $standing->{$factionId} 
        };
    }

    return ($sections, $standingRows);
}

# Fallback for records finalized before players_competing existed: count the
# archived records for this season (SeasonFinalizer creates exactly one per
# competing character).
sub _archived_player_count ($self, $season_id) {
    my $rows = $self->app->season_records->find(
        sub { ($_[0]->{season_id} // '') eq ($season_id // '') }
    );
    return scalar @$rows;
}

1;