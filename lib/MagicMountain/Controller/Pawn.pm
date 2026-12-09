package MagicMountain::Controller::Pawn;
use Mojo::Base 'MagicMountain::Controller', '-signatures';

sub show ($self) {
    my $char = $self->_require_character or return;
    my $type = $self->_active_activity_type($char);
    my $ap   = $char->getCol('action_points') // 0;

    my $calc = $self->pawn_calculator;
    my $has_banned = $calc->has_banned_items($char);
    # Offer cost owned by the pawn activity's transitions table.
    my $offer_cost = $self->pawn->ap_cost_for('offer');

    # If no pawn activity and no banned items or no AP, show closed state
    if ((!$type || $type ne 'pawn') && (!$has_banned || $ap < $offer_cost)) {
        my $format = $self->param('_format');
        if ($format && $format eq 'fragment') {
            $self->stash(pawn_closed => 1, layout => undef);
            return $self->render('pawn/broker', layout => undef);
        }
        $self->render(json => {
            ok          => 1,
            pawn_closed => 1,
            message     => 'The pawn shop is closed.',
        });
        return;
    }

    # Load activity if in a pawn session
    my $deal;
    if ($type && $type eq 'pawn') {
        my $id = $char->getCol('pending_activity_id');
        my $activity = $self->pawn->get($id);
        $deal = $activity ? $activity->customer : undef;
    }

    # ── AP exhaustion (don't interrupt pending results) ────────
    if ($type && $type eq 'pawn' && !$deal && $ap < $offer_cost) {
        my $format = $self->param('_format');
        if ($format && $format eq 'fragment') {
            $self->stash(pawn_ap_exhausted => 1, layout => undef);
            return $self->render('pawn/broker', layout => undef);
        }
        $self->render(json => { ok => 1, pawn_ap_exhausted => Mojo::JSON->true });
        return;
    }

    my $format = $self->param('_format');
    if ($format && $format eq 'fragment') {
        $self->stash(
            pawn_deal => $deal,
            char      => $char,
            layout    => undef,
        );
        return $self->render('pawn/broker', layout => undef);
    }

    $self->render(json => {
        ok   => 1,
        deal => $deal,
    });
}

sub _pawn_action ($self, $action, %params) {
    $self->_activity_action(
        activity           => $self->pawn,
        type               => 'pawn',
        action             => $action,
        params             => \%params,
        # Pawn has no 'begin': 'offer' is the entry action and creates the
        # activity row lazily when none exists.
        lazy_create_action => 'offer',
        no_activity_error  => 'No active pawn visit',
    );
}

sub offer      ($self) { $self->_pawn_action('offer',      %{ $self->req->json }) }
sub dismiss    ($self) { $self->_pawn_action('dismiss') }
sub offer_next ($self) { $self->_pawn_action('offer_next') }

1;
