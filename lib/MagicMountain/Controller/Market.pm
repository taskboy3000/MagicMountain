package MagicMountain::Controller::Market;
use Mojo::Base 'MagicMountain::Controller', '-signatures';

use MagicMountain::Customer;

sub show ($self) {
    my $char = $self->_require_character or return;
    my $type = $self->_active_activity_type($char);
    return $self->rendered(204) unless $type && $type eq 'market';

    my $activity = $self->market->get($char->getCol('pending_activity_id'));
    return $self->rendered(204) unless $activity && $activity->phase ne 'idle';

    my $c = $activity->customer;

    my $pressure = $c ? $activity->budget_pressure_state($c) : undef;
    my $faction_icon_url;
    if ($c->{faction_id}) {
        my $factions = $self->app->factions_data // [];
        for my $f (@$factions) {
            if ($f->{id} eq $c->{faction_id}) {
                $faction_icon_url = $f->{icon} ? $self->url_for('/images') . '/' . $f->{icon} : undef;
                last;
            }
        }
    }

    # Read-only: GET must not mutate state (P1.1). The message lifecycle is
    # owned by the write side — a new offer clears last_message/last_sale
    # (MarketVisit offer), each sale overwrites them, and a new customer
    # starts without them. Consuming on read destroyed the message on any
    # reload, fragment re-render, prefetch, or second tab.
    my $last_sale    = $c ? $c->{last_sale}    : undef;
    my $last_message = $c ? $c->{last_message} : undef;

    my $sell = $char->getCol('skill_selling') // 0;
    my $portrait_url;
    if ($c && $c->{portrait_id}) {
        my $mood = ($c->{irritation} // 0) <= 1 ? 'happy'
                 : ($c->{irritation} // 0) <= 3 ? 'neutral'
                 : 'mad';
        $portrait_url = $self->url_for('/images') . '/portraits/' . $c->{portrait_id} . '_' . $mood . '.svg';
    }
    my $customer = $c ? MagicMountain::Customer->new({
        %$c,
        portrait_url     => $portrait_url,
        faction_icon_url => $faction_icon_url,
        pressure_state   => $pressure ? $pressure->{state}   : undef,
        pressure_label   => $pressure ? $pressure->{display} : undef,
        last_sale        => $last_sale,
        last_message     => $last_message,
        ($sell >= 3 ? (
            budget_min => $c->{soft_budget},
            budget_max => $c->{absolute_budget},
        ) : ()),
    }) : undef;

    my $send_away_url     = $self->url_for('market_send_away');
    my $accept_counter_url = $self->url_for('market_accept_counter');
    my $stand_pat_url      = $self->url_for('market_stand_pat');
    my @actions = ({ label => 'Send Away', attrs => { 'data-action-url' => $send_away_url, 'data-method' => 'POST', id => 'btn-send-away', class => 'mm-btn' } });
    if ($c && $c->{pending_counter}) {
        push @actions, { label => 'Accept Counter-Offer', attrs => { 'data-action-url' => $accept_counter_url, 'data-method' => 'POST', id => 'btn-accept-counter', class => 'mm-btn mm-btn-primary' } };
        push @actions, { label => 'Stand Pat', attrs => { 'data-action-url' => $stand_pat_url, 'data-method' => 'POST', id => 'btn-stand-pat', class => 'mm-btn' } };
    }

    my $format = $self->param('_format');
    if ($format && $format eq 'fragment') {
        $self->stash(customer => $customer, actions => \@actions);
        return $self->render('market/negotiation', layout => undef);
    }

    $self->render(json => {
        ok          => 1,
        market_visit => $customer,
        _self       => { actions => \@actions },
    });
}

sub _market_action ($self, $action, %params) {
    $self->_activity_action(
        activity          => $self->market,
        type              => 'market',
        action            => $action,
        params            => \%params,
        begin_action      => 'begin',
        no_activity_error => 'No active market visit',
    );
}

sub begin          ($self) { $self->_market_action('begin') }
sub offer          ($self) { $self->_market_action('offer', %{ $self->req->json }) }
sub send_away      ($self) { $self->_market_action('send_away') }
sub accept_counter ($self) { $self->_market_action('accept_counter') }
sub stand_pat      ($self) { $self->_market_action('stand_pat') }

1;
