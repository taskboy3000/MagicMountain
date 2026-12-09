package MagicMountain::Controller::Idle;
use Mojo::Base 'MagicMountain::Controller', '-signatures';

sub show ($self) {
    my $char = $self->_require_character or return;
    my $type = $self->_active_activity_type($char);
    return $self->rendered(204) if $type;

    my $ap = $char->getCol('action_points') // 0;
    my $shed_count = scalar @{ $self->shed->find(sub { $_[0]->{char_id} eq $char->getCol('id') }) };

    # Costs come from the activities' transitions tables (Activity.pm
    # "AP ownership"); prospecting's effective cost includes season
    # daily modifiers, so the idle screen never lies about affordability.
    my $can_prospect = $ap >= $self->prospecting->begin_ap_cost;
    my $can_market   = $ap >= $self->market->ap_cost_for('begin') && $shed_count > 0;

    my $format = $self->param('_format');
    if ($format && $format eq 'fragment') {
        $self->stash(
            can_prospect => $can_prospect,
            can_market   => $can_market,
            has_items    => $shed_count > 0,
            ap           => $ap,
        );
        return $self->render('idle/actions', layout => undef);
    }

    $self->render(json => {
        ok          => 1,
        can_prospect => $can_prospect,
        can_market  => $can_market,
        shed_count  => $shed_count,
        _self       => { actions => [] },
    });
}

1;
