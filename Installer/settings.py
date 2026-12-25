import os
app = defines['app']
format = 'UDZO'
files = [app]
symlinks = {'Applications':'/Applications'}
icon = os.path.join(app,'Contents','Resources','DachsClip.icns')
background = defines['background']
window_rect = ((180,120),(660,462))
default_view = 'icon-view'
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_sidebar = False
icon_size = 128
text_size = 13
arrange_by = None
icon_locations = {'DachsClip.app':(160,202),'Applications':(500,202)}
