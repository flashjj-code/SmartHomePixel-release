shader_type canvas_item;
render_mode unshaded;
uniform vec4 glow_color=vec4(1.0,0.706,0.227,1.0);
void fragment(){vec4 center=texture(TEXTURE,UV);vec2 px=TEXTURE_PIXEL_SIZE;float glow=0.0;for(int i=0;i<8;i++){float a=6.2831853*float(i)/8.0;vec2 d=vec2(cos(a),sin(a));glow=max(glow,texture(TEXTURE,UV+d*px).a*1.0);glow=max(glow,texture(TEXTURE,UV+d*px*2.0).a*0.55);glow=max(glow,texture(TEXTURE,UV+d*px*3.0).a*0.28);glow=max(glow,texture(TEXTURE,UV+d*px*4.0).a*0.14);}COLOR=vec4(glow_color.rgb,glow*(1.0-center.a)*glow_color.a);}
