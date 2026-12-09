package MagicMountain::Controller::Pawn;
use Mojo::Base 'MagicMountain::Controller', '-signatures';

sub show ($self) {
    my $char = $self->_require_character or return;

    # The pawn activity owns the broker view model: state selection,
    # flavor text, and the "Offer Another" button rule. The controller
    # only decides transport (fragment vs JSON).
    my $view = $self->pawn->broker_view($char);

    my $format = $self->param('_format');
    if ($format && $format eq 'fragment') {
        return $self->render('pawn/broker', pawn_view => $view, layout => undef);
    }

    # JSON path (bot agent, tests) — historical response shape.
    my %json = (ok => 1);
    $json{pawn_closed}       = 1 if $view->{state} eq 'closed';
    $json{pawn_ap_exhausted} = Mojo::JSON->true if $view->{state} eq 'ap_exhausted';
    $json{deal}              = $view->{deal} if $view->{state} eq 'result';
    $self->render(json => \%json);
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
