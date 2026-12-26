package MagicMountain::Service::Navigation;
use Mojo::Base '-base', '-signatures';

has app => sub { die "app is required" };

my %BASE_TAB = (
    idle => {
        home     => { active => 1, reason => undef },
        prospect => { active => 1, reason => undef },
        bazaar   => { active => 1, reason => undef },
        pawn     => { active => 1, reason => undef },
        pvp      => { active => 1, reason => undef },
        skills   => { active => 1, reason => undef },
    },
    prospecting => {
        home     => { active => 1, reason => undef },
        prospect => { active => 1, reason => undef },
        bazaar   => { active => 0, reason => 'Finish your current expedition first' },
        pawn     => { active => 0, reason => 'Finish your current expedition first' },
        pvp      => { active => 1, reason => undef },
        skills   => { active => 1, reason => undef },
    },
    market => {
        home     => { active => 1, reason => undef },
        prospect => { active => 0, reason => 'Complete your market visit first' },
        bazaar   => { active => 1, reason => undef },
        pawn     => { active => 1, reason => undef },
        pvp      => { active => 1, reason => undef },
        skills   => { active => 1, reason => undef },
    },
);

my %TAB_ID_FOR = (
    home         => 'home',
    idle         => 'prospect',
    result       => 'home',
    prospecting  => 'prospect',
    market       => 'bazaar',
    pawn         => 'pawn',
    pvp          => 'pvp',
    skills       => 'skills',
    account      => 'account',
);

use constant {
    BIT_BAZAAR   => 1,
    BIT_FACTIONS => 2,
    BIT_SKILLS   => 4,
    BIT_INTEL    => 8,
};

sub build_tabs ($self, $char, $type, $explicit_overrides = {}) {
    my $base     = $BASE_TAB{$type // 'idle'} // $BASE_TAB{idle};
    my @tab_ids  = qw(home prospect bazaar pawn pvp skills);
    my $onboarding = $char ? ($char->getCol('onboarding') // 0) : 15;
    my %REQUIRES = (
        bazaar => BIT_BAZAAR,
        pvp    => BIT_INTEL,
        skills => BIT_SKILLS,
    );

    my $overrides = {
        %{ $self->_eligibility_overrides($char, $base, $type) },
        %$explicit_overrides,
    };

    my @tabs;
    for my $id (@tab_ids) {
        next if $REQUIRES{$id} && !($onboarding & $REQUIRES{$id});
        my $entry = { %{ $base->{$id} } };
        if (my $override = $overrides->{$id}) {
            $entry->{active} = $override->{active} if exists $override->{active};
            $entry->{reason} = $override->{reason} if exists $override->{reason};
        }
        push @tabs, {
            id     => $id,
            active => $entry->{active},
            reason => $entry->{reason},
        };
    }
    return \@tabs;
}

# Tab availability is derived from each activity's own AP costs — the
# transitions tables are the single source of truth (see Activity.pm
# "AP ownership"). Never hardcode a threshold here that duplicates an
# ap_cost; change the Action definition and every read side follows.
sub _eligibility_overrides ($self, $char, $base, $type) {
    my $overrides = {};
    return $overrides unless $char;
    my $ap = $char->getCol('action_points') // 0;

    if ($base->{bazaar}{active}) {
        my $cost = $self->app->market->ap_cost_for('begin');
        if ($ap < $cost) {
            $overrides->{bazaar} = { active => 0, reason => 'No AP remaining' };
        } elsif ($self->_shed_count($char) < 1) {
            $overrides->{bazaar} = { active => 0, reason => 'No artifacts in shed' };
        }
    }
    if ($base->{prospect}{active}) {
        # Effective cost: includes any season daily modifier, exactly what
        # Prospecting.begin will enforce.
        my $cost = $self->app->prospecting->begin_ap_cost;
        if ($ap < $cost) {
            $overrides->{prospect} = { active => 0,
                reason => sprintf('Not enough AP (%d required)', $cost) };
        }
    }
    if ($base->{pawn}{active}) {
        # One activity at a time: Controller::_activity_action refuses pawn
        # offers while a different activity is in flight, so the tab must
        # not advertise pawn in that case — same pattern as the prospecting
        # context in BASE_TAB. Without this the pawn view offered PAWN
        # buttons that always 400'd and bounced the player back to market.
        if ($type && $type ne 'pawn') {
            $overrides->{pawn} = { active => 0,
                reason => 'Finish your current market visit first' };
        } else {
            my $cost = $self->app->pawn->ap_cost_for('offer');
            if ($ap < $cost) {
                $overrides->{pawn} = { active => 0, reason => 'No AP remaining' };
            } elsif (!$self->app->pawn_calculator->has_banned_items($char)) {
                $overrides->{pawn} = { active => 0, reason => 'No restricted items' };
            }
        }
    }
    return $overrides;
}

sub _shed_count ($self, $char) {
    return scalar @{ $self->app->shed->find(
        sub { $_[0]->{char_id} eq $char->getCol('id') }
    ) };
}

sub secondary_tabs ($self, $char, $urls = {}) {
    my $muted = $char->getCol('settings_muted') // 0;
    my $onboarding = $char->getCol('onboarding') // 0;
    my @tabs;

    push @tabs, {
        id     => 'factions',
        type   => 'nav',
        active => 1,
        label  => 'FACTIONS',
        fragment_url => $urls->{factions_url},
        target => 'secondary-content',
    } if $onboarding & BIT_FACTIONS;

    push @tabs, {
        id     => 'account',
        type   => 'nav',
        active => 1,
        label  => 'ACCOUNT',
        fragment_url => $urls->{account_url},
        target => 'secondary-content',
    }, {
        id      => 'orientation',
        type    => 'action',
        active  => 1,
        label_live => '?',
        label   => '?',
        fragment_url => $urls->{orientation_url},
        target  => 'primary-content',
    }, {
        id            => 'mute',
        type          => 'toggle',
        active        => 1,
        toggle_state  => $muted,
        key           => 'mute',
        label_live    => $muted ? '[)]' : ')))]',
        label         => $muted ? '[)]' : ')))]',
        labels        => { on => '[)]', off => ')))]' },
        action_url    => $urls->{toggle_url},
        method        => 'POST',
    };

    return \@tabs;
}

sub tab_id_for ($self, $view) {
    return $TAB_ID_FOR{$view} || 'home';
}

sub resolve_view ($self, $stored_view, $active_type, $tabs) {
    my $view = $stored_view || $active_type || 'home';

    if (($view eq 'prospecting' || $view eq 'market' || $view eq 'pawn') && !$active_type) {
        $view = 'home';
    }
    if ($active_type && $view ne $active_type) {
        $view = $active_type;
    }
    if (!$active_type) {
        my $tab_id = $self->tab_id_for($view);
        my ($tab) = grep { $_->{id} eq $tab_id } @$tabs;
        $view = 'home' unless $tab && $tab->{active};
    }
    return $view;
}

1;
