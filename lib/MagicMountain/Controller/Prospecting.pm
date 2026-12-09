package MagicMountain::Controller::Prospecting;
use Mojo::Base 'MagicMountain::Controller', '-signatures';

use MagicMountain::Artifact;

sub show ($self) {
    my $char = $self->_require_character or return;
    my $type = $self->_active_activity_type($char);
    return $self->rendered(204) unless $type && $type eq 'prospecting';

    my $activity = $self->prospecting->get($char->getCol('pending_activity_id'));
    return $self->rendered(204) unless $activity && $activity->phase ne 'idle';

    my $pending = $activity->getCol('pending_event');
    if ($pending && $pending->{choices}) {
        my $resolve_url = $self->url_for('prospecting_resolve_event');
        $_->{attrs}{'data-action-url'} = $resolve_url
            for @{ $pending->{choices} };

        my $format = $self->param('_format');
        if ($format && $format eq 'fragment') {
            $self->stash(event_text => $pending->{text}, choices => $pending->{choices});
            return $self->render(inline => <<~'HTML', layout => undef);
              <div class="mm-panel">
                <div class="mm-panel-header">EVENT</div>
                <div class="mm-panel-body">
                  <p class="mm-text-amber" style="font-size:0.72rem;text-transform:uppercase;letter-spacing:0.05em"><%= $event_text %></p>
                  <div class="mm-flex-center" style="gap:0.5rem;margin-top:0.5rem">
                  %= include 'components/action_buttons', actions => $choices
                  </div>
                </div>
              </div>
HTML
        }
        return $self->render(json => {
            ok     => 1,
            event  => {
                id      => $pending->{event_id},
                choices => $pending->{choices},
            },
            _self  => { actions => [] },
        });
    }

    my $artifact = MagicMountain::Artifact->new($activity->artifact);
    $artifact->icon($self->url_for('/images') . '/artifact_' . $artifact->id . '.svg');

    my $push_url = $self->url_for('prospecting_push');
    my $stop_url = $self->url_for('prospecting_stop');
    my @actions = (
        { label => 'Push', attrs => { 'data-action-url' => $push_url, 'data-method' => 'POST', id => 'btn-push', class => 'mm-btn mm-btn-primary' } },
        { label => 'Stop', attrs => { 'data-action-url' => $stop_url, 'data-method' => 'POST', id => 'btn-stop', class => 'mm-btn mm-btn-primary' } },
    );

    my $format = $self->param('_format');
    if ($format && $format eq 'fragment') {
        $self->stash(artifact => $artifact,
                     actions => \@actions,
                     event => $activity->artifact->{_event_text}
                     ? { text => $activity->artifact->{_event_text} } : undef);
        return $self->render('prospecting/scan', layout => undef);
    }

    $self->render(json => {
        ok          => 1,
        prospecting => $artifact,
        _self       => { actions => \@actions },
    });
}

sub _prospecting_action ($self, $action, %params) {
    $self->_activity_action(
        activity          => $self->prospecting,
        type              => 'prospecting',
        action            => $action,
        params            => \%params,
        begin_action      => 'begin',
        no_activity_error => 'No active expedition',
        before_begin      => sub ($c, $char, $p) {
            $p->{resolve_url} //= $c->url_for('prospecting_resolve_event');
        },
    );
}

sub begin          ($self) { $self->_prospecting_action('begin') }
sub push           ($self) { $self->_prospecting_action('push')  }
sub stop           ($self) { $self->_prospecting_action('stop')  }
sub resolve_event  ($self) { $self->_prospecting_action('resolve_event', %{ $self->req->json }) }

1;
