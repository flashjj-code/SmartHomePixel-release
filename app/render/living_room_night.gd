extends Node2D
## Static material pass, in the same projected room coordinates as the device anchors.
## No light emitters, window projection or daylight texture in this viewport.

const TABLE = [Vector2(265,239),Vector2(307,218),Vector2(335,231),Vector2(335,236),Vector2(331,238),Vector2(331,253),Vector2(327,255),Vector2(327,240),Vector2(293,257),Vector2(293,272),Vector2(289,274),Vector2(289,257),Vector2(270,248),Vector2(270,261),Vector2(266,259)]
const SHELF = [Vector2(310,98),Vector2(321,93),Vector2(353,109),Vector2(353,202),Vector2(341,207),Vector2(310,191)]
const EDGE = "111827"

func face(points, color, outline := true):
	var poly := PackedVector2Array()
	for i in range(0,points.size(),2):
		poly.append(Vector2(points[i],points[i+1]))
	draw_colored_polygon(poly,Color(color))
	if outline:
		poly.append(poly[0])
		draw_polyline(poly,Color(EDGE),1)

func line(x,y,u,v,c,width := 1):
	draw_line(Vector2(x,y),Vector2(u,v),Color(c),width)

func tile(x,y,w,h,c):
	draw_rect(Rect2(x,y,w,h),Color(c))

func plant(x,y,n):
	face([x-6,y-11,x+6,y-11,x+4,y,x-4,y],"46506a")
	line(x-6,y-10,x+6,y-10,"626b80",2)
	for i in 7:
		var dx = (i-3)*n*0.12
		var dy = n*(0.48+0.16*((i*5)%4))
		var u = x+dx
		var v = y-10-dy
		line(x,y-10,u,v,"182d39")
		face([x,y-10,(u+x)*0.5-2,(v+y-10)*0.5,u,v,(u+x)*0.5+2,(v+y-10)*0.5],"345052" if i%2 else "233e45",false)
		line(x,y-10,u,v+2,"496064")

func _draw():
	# Cutaway perimeter and walls.
	face([149,105,320,23,491,105,491,260,320,343,149,260],"22283a")
	face([158,117,320,40,320,173,158,251],"394764")
	face([320,40,482,117,482,251,320,173],"323e58")
	for i in 2:
		var end = 158 if i==0 else 482
		line(320,34,end,112,"242739",12)
		line(320,28,end,106,"475065",2)
		line(320,42,end,120,"151d30",3)
		line(320,169,end,247,"252b41",6)
		line(320,165,end,243,"515870")
		line(end,117,end,255,"4a5064",3)
	# Parallel boards with staggered joints. All planks share the same ambient palette.
	face([158,251,320,173,482,251,320,330],"272f46")
	for i in 27:
		var x = 158+6*i
		var y = 251-78.0*i/27
		line(x,y,x+162,y+78,"343b51" if i%3 else "30384e",5)
		line(x,y+3,x+162,y+81,"1a2439")
		for j in 2:
			var u = 20+(i*31)%65+j*72
			line(x+u,y+u*0.48,x+u+4,y+u*0.48-2,"222a40")
	line(158,252,320,331,"48506a",2)
	line(320,331,482,252,"48506a",2)
	# Dark glazing, muntins, curtains and a framed print.
	face([188,121,263,85,263,166,188,202],"152339")
	for i in 4:
		var x = 190+i*23
		var y = 121-i*11
		line(x,y,x,y+78,"52617b",3)
	for i in 4: line(190,121+25*i,260,87+25*i,"495774",2)
	line(180,123,271,79,"282638",3)
	for x in [186,189,192,195,253,256,259,262]:
		var y = 122-(x-185)*0.48
		line(x,y,x,y+81,"475570" if x%2 else "35415b",3)
	face([278,108,298,98,298,126,278,136],"4b536a")
	line(282,127,294,113,"29334b",4)
	# AC casing, louver.
	face([277,70,309,55,317,59,317,73,284,90,277,86],"515c74")
	face([277,70,309,55,317,59,284,75],"616a80")
	line(286,85,315,71,EDGE,2)
	line(285,79,315,65,"667089")
	# Bookcase. The same silhouette feeds the Room-ID foreground pass.
	draw_colored_polygon(PackedVector2Array(SHELF),Color("171e32"))
	face([341,113,353,109,353,202,341,207],"293249")
	for row in 5:
		var y = 98+row*18
		line(310,y,342,y+16,"4d4b5c",3)
		for j in 7:
			var x = 314+j*4
			var b = y+j*2+17
			line(x,b,x,b-7-(j*7+row)%6,["424c65","363b55","585667","303f54"][(row+j)%4],3)
	line(310,99,310,191,"45495d",3)
	line(342,114,342,206,"444759",3)
	plant(324,102,16)
	plant(343,112,13)
	plant(298,202,35)
	plant(367,208,40)
	# Upholstered sofa with three individual seat backs.
	face([185,211,266,171,300,184,300,218,220,258,185,241],"252c43")
	for j in 3:
		var x = 191+26*j
		var y = 202-13*j
		face([x,y,x+22,y-11,x+29,y+10,x+6,y+22],"48536c")
		face([x+6,y+22,x+29,y+10,x+49,y+19,x+25,y+31],"556079")
		line(x+3,y,x+21,y-9,"657089")
		line(x+25,y+31,x+25,y+48,"343b52",2)
	face([186,207,196,203,223,216,223,248,186,232],"444d65")
	line(187,209,221,225,"626981",3)
	face([206,202,216,196,229,209,218,218],"313d59")
	face([251,185,266,179,273,193,257,201],"5d6177")
	# Console and screen bezel.
	face([375,185,397,175,461,207,461,235,442,246,375,214],"2f334a")
	face([375,185,397,175,461,207,441,218],"50536a")
	for i in 4: line(376+i*21,187+i*10,376+i*21,213+i*10,"151e34")
	line(398,202,418,212,"121b2d",7)
	line(417,192,417,199,EDGE,4)
	line(407,195,427,205,EDGE,3)
	face([393,148,441,171,441,206,393,183],"141c2c")
	line(423,128,471,151,"242b41",4)
	plant(434,133,12)
	plant(460,146,15)
	# Purifier.
	for x in range(-9,10):
		var dy = round(3*x*x/81.0)
		line(462+x,217+dy,462+x,254-dy,"515d74" if x<4 else "38435a")
	line(455,221,468,221,"182537",4)
	tile(456,228,3,4,"212e45")
	# Woven rug, coffee table and books.
	face([221,264,319,215,385,247,287,297],"474b60")
	for i in range(3,30,3):
		line(221+2*i,264+i,319+2*i,215+i,"343c53")
	for i in range(4,49,4):
		line(221+2*i,264-i,287+2*i,297-i,"53566b")
	draw_colored_polygon(PackedVector2Array(TABLE),Color("1c2337"))
	face([265,239,307,218,335,231,292,252],"49485c")
	line(267,240,292,252,"606077",2)
	line(301,229,313,235,"192437",6)
	line(302,227,314,233,"44576b",4)
	tile(285,232,6,7,"657084")
	tile(286,232,4,2,"232b40")
