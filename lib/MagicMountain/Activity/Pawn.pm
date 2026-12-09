package MagicMountain::Activity::Pawn;
use Modern::Perl;
use Mojo::Base 'MagicMountain::Activity', '-signatures';

use MagicMountain::Action;

has transitions => sub {
    { idle   => [MagicMountain::Action->new(id => 'offer',   ap_cost => 1),
                 MagicMountain::Action->new(id => 'dismiss', ap_cost => 0)],
      result => [MagicMountain::Action->new(id => 'dismiss',    ap_cost => 0),
                 MagicMountain::Action->new(id => 'offer_next', ap_cost => 0)] }
};

has _activity_type => sub { 'pawn' };

sub create ($self, %params) {
    $params{type}  //= 'pawn';
    $params{phase} //= 'idle';
    return $self->SUPER::create(%params);
}

sub _pick_flavor ($self, $outcome) {
    my $data = $self->content_data or return;
    my $lines = $data->{$outcome} or return;
    return $lines->[int(rand(scalar @$lines))];
}

# ── Broker view model ───────────────────────────────────────────────
# Finished view model for templates/pawn/broker.html.ep. The template
# renders this blindly: state selection, flavor-text picking, and the
# "Offer Another" button rule (a game decision owned by the pawn
# calculator) all live here — never in the template.
#
#   { state => 'closed' | 'ap_exhausted' | 'result' | 'idle',
#     message         => flavor text (closed/idle states),
#     deal            => customer result hash (result state),
#     can_offer_next  => bool (result state; true while banned stock remains) }
sub broker_view ($self, $char) {
    my $ap         = $char->getCol('action_points') // 0;
    # Offer cost owned by the transitions table.
    my $offer_cost = $self->ap_cost_for('offer');
    my $has_banned = $self->app->pawn_calculator->has_banned_items($char);

    # Is a pawn session in flight? The pending FK is resolved through the
    # shared activities store; a dangling or foreign-type FK means "no".
    my $in_session = 0;
    my $id         = $char->getCol('pending_activity_id');
    if ($id) {
        my $row = $self->store->get($id);
        $in_session = $row && ($row->getCol('type') // '') eq 'pawn';
    }

    # No session and the shop cannot serve you (nothing pawnable, or no
    # budget for even one offer) — closed.
    if (!$in_session && (!$has_banned || $ap < $offer_cost)) {
        return {
            state   => 'closed',
            message => $self->_pick_flavor('closed') // 'The pawn shop is closed.',
        };
    }

    if ($in_session) {
        my $deal = $self->get($id)->customer;

        # A pending result wins over AP exhaustion — never interrupt it.
        if ($deal && $deal->{outcome}) {
            return {
                state          => 'result',
                deal           => $deal,
                can_offer_next => $has_banned ? 1 : 0,
            };
        }

        if ($ap < $offer_cost) {
            return { state => 'ap_exhausted' };
        }
    }

    return {
        state   => 'idle',
        message => $self->_pick_flavor('arrival')
            // 'The broker eyes your restricted goods.',
    };
}

sub offer ($self, $char, %params) {
    my $shed_item_id = $params{shed_item_id} or die "shed_item_id is required";
    $self->check_ap($char, 'offer');

    my $item = $self->app->shed->get($shed_item_id);
    die "shed item not found" unless $item;
    die "shed item belongs to another character"
        unless $item->getCol('char_id') eq $char->getCol('id');
    
    my $calc = $self->app->pawn_calculator;
    my $lookup = $calc->banned_trait_lookup;
    my $behaviors = $item->getCol('behaviors') // [];
    my $has_banned = grep { $lookup->{$_} } @$behaviors;
    die "item has no banned traits" unless $has_banned;

    my $decayed = $item->getCol('decayed_value') // $item->getCol('original_value') // 0;
    my $premium_mult = $calc->premium_multiplier;
    my $seizure_chance = $calc->seizure_chance($decayed);
    $seizure_chance = $calc->apply_smuggling($char, $seizure_chance);
    my $offer_value = int($decayed * $premium_mult);

    $self->save;
    my $id = $self->getCol('id');
    my $newActionPoints = $char->getCol('action_points') - $self->{_current_action}->ap_cost;
    $char->setCol('action_points', $newActionPoints);
    $char->setCol('pending_activity_id', $id);

    my $seized = 0;
    if (rand() < $seizure_chance) {
        my $smuggle = $char->getCol('skill_smuggling') // 0;
        my $reroll_used = $char->getCol('smuggle_reroll_used') // 0;
        if ($smuggle >= 4 && !$reroll_used) {
            $char->setCol('smuggle_reroll_used', 1);
            $seized = 1 if rand() < $seizure_chance;
        } else {
            $seized = 1;
        }
    }

    my $season = $self->app->active_season;

    if ($seized) {
        if ($self->app->can('brokers_cache')) {
            $self->app->brokers_cache->log_entry(
                season_id     => $season ? $season->getCol('id') : undef,
                player_id     => $char->getCol('account_id'),
                artifact_id   => $item->getCol('artifact_id'),
                decayed_value => $decayed,
                behaviors     => $behaviors,
                char_name     => $char->getCol('name'),
            );
        }

        $self->app->shed->delete($shed_item_id);

        my $narrative = $self->_pick_flavor('seizure')
            // "The authorities raid the pawn shop and seize your goods!";

        $self->_log_event($char, {
            type           => 'pawn_seizure',
            shed_item_id   => $shed_item_id,
            artifact_id    => $item->getCol('artifact_id'),
            value          => $decayed,
            seizure_chance => $seizure_chance,
            narrative      => $narrative,
        });

        $char->setCol('result', {
            outcome      => 'seized',
            icon         => 'ALERT',
            outcome_text => 'SEIZED!',
            message      => $narrative,
            item_name    => $item->getCol('artifact_id'),
        });
        $char->setCol('current_view', 'pawn');
        $self->phase('result');
        $self->customer({ outcome => 'seized', value => 0, premium_mult => $premium_mult, seizure_chance => $seizure_chance });
        $self->save;
        $char->save;

        return {
            view => {
                ok           => 1,
                result       => 'seized',
                value        => 0,
                premium_mult => $premium_mult,
                message      => $narrative,
                player       => $self->_player_snapshot($char),
            },
        };
    }

    $char->setCol('scrap', $char->getCol('scrap') + $offer_value);
    $char->setCol('score', $char->getCol('score') + $offer_value);
    $self->app->shed->delete($shed_item_id);

    my $narrative = $self->_pick_flavor('sale')
        // sprintf("The broker counts out %d scrap and hands it over.", $offer_value);

    $self->_log_event($char, {
        type           => 'pawn_sale',
        shed_item_id   => $shed_item_id,
        artifact_id    => $item->getCol('artifact_id'),
        value          => $offer_value,
        premium_mult   => $premium_mult,
        seizure_chance => $seizure_chance,
        narrative      => $narrative,
    });

    $char->setCol('result', {
        outcome      => 'sold',
        icon         => 'SCRAP',
        outcome_text => 'SOLD',
        value        => $offer_value,
        premium_mult => $premium_mult,
        message      => $narrative,
        item_name    => $item->getCol('artifact_id'),
    });
    $char->setCol('current_view', 'pawn');
    $self->phase('result');
    $self->customer({ outcome => 'sold', value => $offer_value, premium_mult => $premium_mult, seizure_chance => $seizure_chance });
    $self->save;
    $char->save;

    return {
        view => {
            ok           => 1,
            result       => 'sold',
            value        => $offer_value,
            premium_mult => $premium_mult,
            message      => $narrative,
            player       => $self->_player_snapshot($char),
        },
    };
}

sub dismiss ($self, $char, %params) {
    $self->delete;
    $char->setCol('pending_activity_id', undef);
    $char->setCol('current_view', 'home');
    $char->setCol('result', undef);
    $char->save;

    $self->_log_event($char, {
        type      => 'pawn_dismiss',
        narrative => sprintf("%s leaves the pawn shop.", $char->getCol('name') // 'unknown'),
    });

    return {
        view => {
            ok      => 1,
            result  => 'dismissed',
            message => 'You leave the pawn shop.',
            player  => $self->_player_snapshot($char),
        },
    };
}

sub offer_next ($self, $char, %params) {
    $self->phase('idle');
    $self->customer(undef);
    $self->save;

    $char->setCol('result', undef);
    $char->setCol('current_view', 'pawn');
    $char->save;

    return {
        view => {
            ok      => 1,
            result  => 'offer_next',
            message => 'Select another item to pawn.',
            player  => $self->_player_snapshot($char),
        },
    };
}

sub _player_snapshot ($self, $char) {
    return {
        action_points => $char->getCol('action_points'),
        scrap         => $char->getCol('scrap'),
        score         => $char->getCol('score'),
    };
}

1;
