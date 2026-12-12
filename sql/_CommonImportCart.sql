SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO

/*
	GÜVENLİK DÜZENLEMESİ - _CommonImportCart

	Prosedürün işi: CartDetailTemp (sepet import ara tablosu) içindeki satırları temizleyip doğrular,
	paket miktarı hatası varsa hata döner, yoksa satırları CartDetail (gerçek sepet) tablosuna
	günceller / ekler.

	Giderilen açıklar:
	1) @DBName doğrudan 'USE ' + @DBName ile iki yerde (@SQL ve @SQL1) dinamik SQL'e gömülüyordu -> SQL Injection (KRİTİK).
	   Çözüm: DB_ID() ile varlık kontrolü + QUOTENAME() + [db].sys.sp_executesql ile hedef DB'de çalıştırma.
	   İki USE satırı kaldırıldı, sorgu zaten hedef DB'de çalışıyor.
	2) @CustomerID 7 yerde string olarak gömülüyordu. Tipi UNIQUEIDENTIFIER olduğu için injection mümkün değildi,
	   ancak tüm dinamik SQL'in tek parametre ile çalışması için sp_executesql parametresine çevrildi.
	   Eski karşılaştırmanın birebir aynı kalması için parametre NVARCHAR(50) (eski CAST ile aynı metin) olarak geçiliyor.

	Dönen sütunlar (ErrorCode, Error), result set yapısı ve iş mantığı DEĞİŞTİRİLMEDİ.
	Mevcut çift tire yorumları blok yorum formatına çevrildi (işleve etkisi yok).
*/
ALTER PROCEDURE [dbo].[_CommonImportCart]
	@Trantype [int] = 1,	/* KULLANILMIYOR: Prosedürde hiç TranType dalı yok, hangi değer gelirse gelsin aynı import işlemi yapılır. */
	@CopyImages [nvarchar](3) = 'YES',	/* KULLANILMIYOR */
	@ProblemImageCode [nvarchar](max) = '',	/* KULLANILMIYOR */
	@IntegrationType [nvarchar](200) = 0, /* IntegrationType=0 ise erp IntegrationType= ise xml */ /* KULLANILMIYOR */
	@AddressTemp int=0,  /* şu anda iptal servisten silince uçur sonra */ /* KULLANILMIYOR */
	@Return int=0,	/* KULLANILMIYOR */
	@CustomerID uniqueidentifier =null,
	@AppRowID [nvarchar](max)=null,	/* KULLANILMIYOR */
	@Filter [nvarchar](200)=null,	/* KULLANILMIYOR */
	@CompanyID int=0,	/* KULLANILMIYOR */
	@Web [nvarchar](max)=null,	/* KULLANILMIYOR */
	@Delete int=0,	/* KULLANILMIYOR */
	@CreateImage int=0,	/* KULLANILMIYOR */
	@ProductTableStockType int=2,	/* KULLANILMIYOR */
	@All nvarchar='0',	/* KULLANILMIYOR. Not: uzunluk verilmediği için NVARCHAR(1)'dir. */
	@PlatformID int =null, /* 1 ise B2B 2 ise B2C */ /* KULLANILMIYOR */
	@MemberCode [nvarchar](max)=null,	/* KULLANILMIYOR */
	@Password [nvarchar](max)=null,	/* KULLANILMIYOR. GÜVENLİK: Kullanılmayan şifre parametresi; çağıranlar şifre gönderiyorsa gereksiz yere loglara/trace'e düşebilir, çağıranlardan kaldırılması önerilir. */
	@LanguageCode nvarchar(2) ='TR',	/* KULLANILMIYOR: Hata mesajı sorgusunda dil 'TR' sabit yazılmış, bu parametre kullanılmıyor. */
	@DepotCode nvarchar(4) =null,	/* KULLANILMIYOR: Depo CartDetailTemp.DepotCode'dan alınıyor. */
	@DBName nvarchar(150) = null,
	@CustomerGroupID int=null	/* KULLANILMIYOR: Müşteri grubu Customer tablosundan alınıyor. */
WITH EXECUTE AS CALLER
AS




/* GEREKSİZ (yorum satırına alınmış eski kod):
declare @DBName nvarchar(200)
set @DBName=(SELECT DB_NAME() AS DataBaseName)
*/

/* GEREKSİZ: Aşağıdaki değişkenlerin hiçbiri kullanılmıyor: @CurrencyID, @ExchangePrice, @CurrencyToken, @CurrencyCode,
   @IncreaseRate, @ProductWithImages, @ReturnCode, @String, @SQL2a, @CustomerGroup, @counter1, @RowCount, @LogID */
Declare @CurrencyID int=0
Declare @ExchangePrice decimal (18,6)=1
Declare @CurrencyToken nvarchar(3)='', @CurrencyCode nvarchar(4)=''
Declare @IncreaseRate float
Declare @ProductWithImages int


DECLARE @ReturnCode INT

declare @String nvarchar(4000)
declare @SQL nvarchar(max)
declare @SQL1 nvarchar(max)
declare @SQL2 nvarchar(max)
declare @SQL2a nvarchar(max)
declare @SQL3 nvarchar(max)


Declare @CustomerGroup nvarchar(250)
DECLARE @counter1 INT
SET @counter1 = 1

Declare @RowCount int
set @RowCount=0

declare @LogID  int=0

DECLARE @ExecProc nvarchar(300)
DECLARE @CustomerIDStr nvarchar(50)



BEGIN

/*
	Eski kodda @CustomerID NULL ise tüm dinamik SQL parçaları NULL olur ve EXEC hiçbir şey çalıştırmazdı.
	Aynı davranış korunuyor: sessizce çıkılıyor.
*/
IF @CustomerID IS NULL
	RETURN;

/*
	Eski kodda @DBName NULL ise sadece @SQL2+@sql3 kalır ve sözdizimi hatası ile hiçbir şey çalışmadan
	düşerdi (test ile doğrulandı). Aynı şekilde hata dönülüyor.
*/
IF @DBName IS NULL
BEGIN
	RAISERROR(N'DBName boş olamaz.', 16, 1);
	RETURN;
END

/* Var olmayan / hatalı DB adı engellenir (eski kodda USE hata veriyordu). */
IF DB_ID(@DBName) IS NULL
BEGIN
	RAISERROR(N'Geçersiz veritabanı adı.', 16, 1);
	RETURN;
END

/*
	'USE db;' yerine hedef DB'nin kendi sp_executesql'i kullanılıyor (injection'a kapalı).
	ÖNERİ: Erişilebilecek DB'ler bir whitelist tablosu ile sınırlandırılmalı.
*/
SET @ExecProc = QUOTENAME(@DBName) + N'.sys.sp_executesql';

/* Eski koddaki cast(@CustomerID as nvarchar(50)) ile birebir aynı metin; karşılaştırmalar aynı şekilde çalışır. */
SET @CustomerIDStr = CAST(@CustomerID AS nvarchar(50));

/*
	BÖLÜM 1 (@SQL): CartDetailTemp temizleme ve paket miktarı kontrolü.

	GÜVENLİK / VERİ SIZINTISI (DEĞİŞTİRİLMEDİ, KONTROL EDİLMELİ):
	- Bu bölümdeki UPDATE / DELETE'lerin çoğu ve paket miktarı kontrolü CustomerID ile filtrelenmiyor.
	  CartDetailTemp aynı anda birden fazla müşteri tarafından kullanılıyorsa:
	  a) Bir müşterinin hata mesajında (@ErrorString) BAŞKA müşterilerin ürün kodları dönebilir.
	  b) Başka bir müşterinin hatalı satırı yüzünden bu müşterinin import'u iptal olup satırları silinebilir.
	  c) Bir müşterinin çağrısı başka müşterilerin satırlarını güncelleyip silebilir.
	  Öneri: İlgili sorgulara "CustomerID = @CustomerID" filtresi eklenmesi. İşlevi değiştireceği için uygulanmadı.
	- _TestShopproMain.dbo.BankGlobalMessages: Hata mesajı sabit olarak bir TEST veritabanından okunuyor.
	  Canlı ortamda test DB'ye bağımlılık hem güvenlik hem işlev riski taşır. Değiştirilmedi.
	- Hata mesajı dili 'TR' sabit, @LanguageCode kullanılmıyor.
	- BankGlobalMessages'ta 'CartPackageQuantity' kaydı yoksa CROSS JOIN boş döner ve paket hatası sessizce atlanır.
	- GEREKSİZ: "COALESCE(...) + + tbl1.ProductCode" içindeki ikinci "+" etkisiz (unary plus).
	- Tarih sabitleri ('01.01.2000', '01.01.2222') sunucunun dil/DATEFORMAT ayarına bağlıdır.
*/
set @SQL=''	/* Eskiden: 'USE ' + @DBName + ';' (injection). Artık [db].sys.sp_executesql kullanılıyor. */
set @SQL +='

DECLARE @ErrorString NVARCHAR(max)

if exists (select top 1 ProductVariationCode from CartDetailTemp where ProductVariationCode is null)
Begin
update CartDetailTemp set ProductVariationCode=ProductVariation.ProductVariationCode from CartDetailTemp
Join ProductVariation on ProductVariation.Barcode = CartDetailTemp.Barcode
End

update CartDetailTemp set CartDetailTemp.Quantity= Replace( CartDetailTemp.Quantity,'','',''.'')

update CartDetailTemp set CartDetailTemp.Quantity=1 where  isnull(CartDetailTemp.Quantity,'''')=''''

select  @ErrorString= COALESCE( @ErrorString + '','', '''') + + tbl1.ProductCode  + '' '' +  Replace(tbl2.Description,''@PackageQuantity'',tbl1.PackageQuantity) from
(SELECT         CartDetailTemp.ProductCode,Product.PackageQuantity
FROM            CartDetailTemp INNER JOIN
                         Product ON CartDetailTemp.ProductCode = Product.ProductCode
WHERE   cast(CartDetailTemp.Quantity as decimal (38,19)) % cast(Product.PackageQuantity as decimal (38,19))>0
and not CartDetailTemp.ProductCode is null
) as tbl1

cross join
(
SELECT        Code as ErrorCode, BankGlobalMessages.Description
FROM            _TestShopproMain.dbo.BankGlobalMessages
WHERE        (Code = ''CartPackageQuantity'') AND (LanguageCode = ''TR'') ) as tbl2


if  @@ROWCOUNT>0
BegIN
select ''CartPackageQuantity'' as ErrorCode, @ErrorString as Error
delete from CartDetailTemp where customerID=@CustomerID
	return
End

update cartdetailtemp set Price=dbo.FnConvertToFloat(Price)
,ProductCode=dbo.FnCleanAndTrimString(CartDetailTemp.ProductCode)
,Barcode=dbo.FnCleanAndTrimString(CartDetailTemp.Barcode)
,ProductvariationCode=dbo.FnCleanAndTrimString(CartDetailTemp.ProductvariationCode)
,Quantity=dbo.FnConvertToFloat(CartDetailTemp.Quantity)

/* Miktarı 0 olanlar sepete eklenmesin */
delete from CartDetailTemp where cast(Quantity as decimal(38,19)) = 0 and CustomerID=@CustomerID

delete from cartdetailtemp where isnull(CartDetailTemp.Barcode,'''')='''' and isnull(CartDetailTemp.ProductVariationCode,'''')='''' and isnull(CartDetailTemp.ProductCode,'''')='''' and isnull(ProductID,'''')='''' and isnull(ProductNote,'''')=''''

update cartdetailtemp set CartDetailTemp.Barcode=null where  isnull(CartDetailTemp.ProductVariationCode,'''')<>''''

'
/* GEREKSİZ (yorum satırına alınmış eski kod):
EXECUTE sp_executesql @SQL
return
*/

/*
	BÖLÜM 2 (@SQL1 + @SQL2): Varyasyon kodu / barkod ile gelen satırlar.
	Sepette aynı fiyat ve aynı iskontoyla zaten varsa miktarı artırır (UPDATE), yoksa yeni satır ekler (INSERT).
*/
set @SQL1=''	/* Eskiden: 'USE ' + @DBName + ';' (injection). Batch ortasındaki bu ikinci USE da gereksizdi. */
set @SQL1 += '
if   exists (select top 1 ProductCode from CartDetailTemp where (ISNULL(CartDetailTemp.ProductVariationCode, N'''') <>'''') or  ISNULL(CartDetailTemp.Barcode, N'''')<>'''')
BEGIN

update cartdetail
set
CartDetail.CartTime =1,
CartDetail.ExpiryDate=DATEADD(MINUTE,30,GETDATE()) ,
cartdetail.Quantity=cartdetail.Quantity+CartDetailTemp.Quantity
FROM            ProductVariation INNER JOIN
                         Price ON ProductVariation.ProductID = Price.ProductID    RIGHT OUTER JOIN
                   	     CartDetailTemp ON


				'
				set @SQL1 += '


				  ISNULL(ProductVariation.ProductVariationCode, N'''') = ISNULL(CartDetailTemp.ProductVariationCode, N'''') and isnull(ProductVariation.ProductVariationCode,'''')<>''''
			'


						 set @SQL1 += '  LEFT OUTER JOIN
                         CartDetail ON Price.PriceID = CartDetail.PriceID and CartDetail.customerID=CartDetailTemp.customerID
						  and
						 isnull(/*Farklı fiyata güncellemsin yeni kayıt eklesin*/
							case
							when  Price.Price=0.0 then 0
							when	CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))=0.0 then 0
							else
								case
									WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.2222'')  and (isnull(Price.PriceValue,0)<>0 or isnull(Price.PriceRatio,0)<>0) THEN
								cast ((1-CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))/ CAST(ISNULL(iif(Price.PriceValue=0,Price.Price,Price.PriceValue),0)*(100-ISNULL(Price.PriceRatio,0))/100 AS DECIMAL(18,6))  )*100 AS DECIMAL(18,6))
									ELSE
								cast ((1-CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))/Price.Price)*100 AS DECIMAL(18,2))
								end
							end ,0)

							=isnull(CartDetail.SpecialDiscount4,0)
WHERE      ProductVariation.Active=1 and CartDetailTemp.CustomerID=@CustomerID and (Price.CustomerGroupID =(SELECT  CustomerGroupID  FROM  Customer   WHERE        (CustomerID = @CustomerID)))  AND    CartDetailTemp.Quantity>=isnull(Price.MinQuantity,0)
and CartDetailTemp.Quantity<=isnull(iif(Price.MaxQuantity=0,1000000,Price.MaxQuantity),1000000) and
(isnull(CartDetailTemp.ProductVariationCode,'''')<>'''' or isnull(CartDetailTemp.Barcode,'''')<>'''')



'

set @SQL2 = '

insert into cartdetail (CartTime,ExpiryDate,ProductVariationID,ProductID,Quantity,CustomerID,PriceID,SpecialDiscount4,IsItCartPromotion,DepotID,CustomerAddressID)

SELECT    distinct   1,DATEADD(MINUTE,30,GETDATE()) , ProductVariation.ProductVariationID, ProductVariation.ProductID, CartDetailTemp.Quantity, CartDetailTemp.customerID, Price.PriceID,
case
when  Price.Price=0 then 0
when	CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))=0 then 0
else
 case
	WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.2222'')  and (isnull(Price.PriceValue,0)<>0 or isnull(Price.PriceRatio,0)<>0) THEN
	cast ((1-CAST(REPLACE(iif(CartDetailTemp.Price>Price.Price,Price.Price,CartDetailTemp.Price),'','',''.'') AS DECIMAL(18,6))/ CAST(ISNULL(iif(Price.PriceValue=0,Price.Price,Price.PriceValue),0)*(100-ISNULL(Price.PriceRatio,0))/100 AS DECIMAL(18,6))  )*100 AS DECIMAL(18,6))
	ELSE
	cast ((1-CAST(REPLACE(iif(CartDetailTemp.Price>Price.Price,Price.Price,CartDetailTemp.Price),'','',''.'') AS DECIMAL(18,6))/Price.Price)*100 AS DECIMAL(18,2))
	end

End as SpecialDiscount4,0,Depot.DepotID,CustomerAddress.CustomerAddressID

FROM            ProductVariation INNER JOIN
                         Product ON ProductVariation.ProductID = Product.ProductID
						 inner join Price on Price.ProductID=Product.ProductID and Price.ProductVariationID=ProductVariation.ProductVariationID
						    RIGHT OUTER JOIN
                                   CartDetailTemp on
								   		 '
			set @SQL2 += '

				  ISNULL(ProductVariation.ProductVariationCode, N'''') = ISNULL(CartDetailTemp.ProductVariationCode, N'''') and isnull(ProductVariation.ProductVariationCode,'''')<>''''
				'
						 set @SQL2 += '
						 LEFT JOIN Depot on Depot.DepotCode=CartDetailTemp.DepotCode
						 LEFT JOIN CustomerAddress on CustomerAddress.AddressDefinition=CartDetailTemp.DepotCode
						   LEFT OUTER JOIN
                         CartDetail ON Price.PriceID = CartDetail.PriceID and CartDetail.customerID=CartDetailTemp.customerID
						  and
						isnull(/*Farklı fiyata güncellemsin yeni kayıt eklesin*/
							case
							when  Price.Price=0.0 then 0
							when	CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))=0.0 then 0
							else
								case
									WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.2222'')  and (isnull(Price.PriceValue,0)<>0 or isnull(Price.PriceRatio,0)<>0) THEN
								cast ((1-CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))/ CAST(ISNULL(iif(Price.PriceValue=0,Price.Price,Price.PriceValue),0)*(100-ISNULL(Price.PriceRatio,0))/100 AS DECIMAL(18,6))  )*100 AS DECIMAL(18,6))
									ELSE
								cast ((1-CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))/Price.Price)*100 AS DECIMAL(18,2))
								end
							end ,0)

							=isnull(CartDetail.SpecialDiscount4,0)

WHERE     ProductVariation.Active=1 and  CartDetailTemp.CustomerID=@CustomerID and (Price.CustomerGroupID =(SELECT  CustomerGroupID  FROM  Customer   WHERE        (CustomerID = @CustomerID)))  AND
CartDetailTemp.Quantity>=isnull(Price.MinQuantity,0)
and CartDetailTemp.Quantity<=isnull(iif(Price.MaxQuantity=0,1000000,Price.MaxQuantity),1000000) and
(isnull(CartDetailTemp.ProductVariationCode,'''')<>''''
or isnull(CartDetailTemp.Barcode,'''')<>'''') and Cartdetail.ID is null

'

set @SQL2 += ' END '

/*
	BÖLÜM 3 (@sql3): Ürün kodu / kısa kod / ProductID ile gelen (varyasyonsuz) satırlar.
	Sepette aynı fiyat ve iskontoyla varsa miktarı ve notu günceller, yoksa yeni satır ekler.
	ProductID = -3 olan satırlar kodsuz serbest ürün olarak (ProductNameWithNoCode) eklenir.
	Sonunda başarı sonucu döner: ErrorCode = 0, Error = ''.

	MANTIK UYARISI (DEĞİŞTİRİLMEDİ): UPDATE'teki "CartDetailTemp ON (... or ...) and ... or ProductID = ProductID"
	koşulunda parantez eksik; AND, OR'dan önce işlendiği için ProductID eşleşmesi diğer koşullardan bağımsız çalışır.
	Bilinçli değilse kontrol edilmeli.
	NOT: Hiçbir işlem transaction içinde değil; ortada hata olursa CartDetail kısmen güncellenmiş kalabilir.
*/
set @sql3='
if   exists (select top 1 ProductCode from CartDetailTemp where (isnull(ProductCode,'''')<>''''  and ( ISNULL(CartDetailTemp.ProductVariationCode, N'''') ='''' or ISNULL(CartDetailTemp.ProductVariationCode, N'''') =''0'')) or  ISNULL(CartDetailTemp.ProductID, N'''')<>'''')
BEGIN
update cartdetail
set
ProductNote=CartDetailTemp.ProductNote,
CartDetail.CartTime =1,
CartDetail.ExpiryDate=DATEADD(MINUTE,30,GETDATE()) ,
cartdetail.Quantity=cartdetail.Quantity+CartDetailTemp.Quantity
FROM            ProductVariation INNER JOIN
                         Product ON ProductVariation.ProductID = Product.ProductID
						 inner join Price on Price.ProductID=Product.ProductID
						    RIGHT OUTER JOIN
                         CartDetailTemp ON
						 (
							ISNULL(Product.ProductCode, N'''') = ISNULL(CartDetailTemp.ProductCode, N'''')
							or
							ISNULL(Product.ProductShortCode, N'''') = ISNULL(CartDetailTemp.ProductCode, N'''')
						 )
						 and isnull(CartDetailTemp.ProductCode,'''') <>''''
						 or ISNULL(Product.ProductID, N'''') = ISNULL(CartDetailTemp.ProductID, N'''')

						INNER JOIN
                         CartDetail ON Price.PriceID = CartDetail.PriceID and CartDetail.customerID=CartDetailTemp.customerID
						  and
						isnull(
							case
							when  Price.Price=0.0 then 0
							when	CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))=0.0 then 0
							else
								case
									WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.2222'')  and (isnull(Price.PriceValue,0)<>0 or isnull(Price.PriceRatio,0)<>0) THEN
								cast ((1-CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))/ CAST(ISNULL(iif(Price.PriceValue=0,Price.Price,Price.PriceValue),0)*(100-ISNULL(Price.PriceRatio,0))/100 AS DECIMAL(18,6))  )*100 AS DECIMAL(18,6))
									ELSE
								cast ((1-CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))/Price.Price)*100 AS DECIMAL(18,2))
								end
							end ,0)

							=isnull(CartDetail.SpecialDiscount4,0)
						 WHERE      ProductVariation.Active=1 and CartDetailTemp.CustomerID=@CustomerID and (Price.CustomerGroupID =(SELECT  CustomerGroupID  FROM  Customer   WHERE        (CustomerID = @CustomerID)))
						 and CartDetailTemp.Quantity>=isnull(Price.MinQuantity,0)
						 and CartDetailTemp.Quantity<=isnull(iif(Price.MaxQuantity=0,1000000,Price.MaxQuantity),1000000)
						 and  (ProductVariation.VariationID = 0)  and ISNULL(CartDetailTemp.ProductVariationCode, N'''') ='''' and ISNULL(CartDetailTemp.ProductCode, N'''') <>'''''

set @sql3+='


insert into cartdetail (ProductNameWithNoCode,ProductNote,CartID,CartTime,ExpiryDate,ProductVariationID,ProductID,Quantity,CustomerID,PriceID,SpecialDiscount4,IsItCartPromotion,DepotID)

SELECT   distinct iif(CartDetailTemp.ProductID=-3,CartDetailTemp.ProductCode,Null),CartDetailTemp.ProductNote,CartDetailTemp.CartID, 1,DATEADD(MINUTE,30,GETDATE()), ProductVariation.ProductVariationID, isnull(Product.ProductID,CartDetailTemp.ProductID), CartDetailTemp.Quantity, CartDetailTemp.customerID, Price.PriceID,
case
when  Price.Price=0.0 then 0
when	CAST(REPLACE(isnull(nullif(CartDetailTemp.Price,''''),0),'','',''.'') AS DECIMAL(18,6))=0.0 then 0
else
 	case
	WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate,''01.01.2222'')  and (isnull(Price.PriceValue,0)<>0 or isnull(Price.PriceRatio,0)<>0) THEN
	cast ((1-CAST(REPLACE(iif(CartDetailTemp.Price>Price.Price,Price.Price,CartDetailTemp.Price),'','',''.'') AS DECIMAL(18,6))/ CAST(ISNULL(iif(Price.PriceValue=0,Price.Price,Price.PriceValue),0)*(100-ISNULL(Price.PriceRatio,0))/100 AS DECIMAL(18,6))  )*100 AS DECIMAL(18,6))
	ELSE
	cast ((1-CAST(REPLACE(iif(CartDetailTemp.Price>Price.Price,Price.Price,CartDetailTemp.Price),'','',''.'') AS DECIMAL(18,6))/Price.Price)*100 AS DECIMAL(18,2))
	end

End as SpecialDiscount4  ,0,Depot.DepotID




FROM            CartDetailTemp
						   RIGHT OUTER JOIN
                         Product ON ISNULL(Product.ProductID, N'''') = ISNULL(CartDetailTemp.ProductID, N'''')
						 OR (
								(
									ISNULL(Product.ProductCode, N'''') = ISNULL(CartDetailTemp.ProductCode, N'''')
									or
									ISNULL(Product.ProductShortCode, N'''') = ISNULL(CartDetailTemp.ProductCode, N'''')
								)
							and isnull(CartDetailTemp.ProductCode,'''') <>''''
						)
INNER JOIN
                         ProductVariation ON Product.ProductID = ProductVariation.ProductID INNER JOIN
                         Price ON ProductVariation.ProductID = Price.ProductID   and ProductVariation.Active=1
						and (Price.CustomerGroupID =(SELECT  CustomerGroupID  FROM  Customer   WHERE        (CustomerID = @CustomerID)))
						  LEFT JOIN Depot on Depot.DepotCode=CartDetailTemp.DepotCode
						  LEFT OUTER JOIN
                         CartDetail ON Price.PriceID = CartDetail.PriceID and CartDetail.customerID=CartDetailTemp.customerID
						 and CartDetailTemp.Quantity>=isnull(Price.MinQuantity,0)
						 and CartDetailTemp.Quantity<=isnull(iif(Price.MaxQuantity=0,1000000,Price.MaxQuantity),1000000)
						 and  (ProductVariation.VariationID = 0)
						  and
						 isnull(
							case
							when  Price.Price=0.0 then 0
							when	CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))=0.0 then 0
							else
								case
									WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.2222'')  and (isnull(Price.PriceValue,0)<>0 or isnull(Price.PriceRatio,0)<>0) THEN
								cast ((1-CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))/ CAST(ISNULL(iif(Price.PriceValue=0,Price.Price,Price.PriceValue),0)*(100-ISNULL(Price.PriceRatio,0))/100 AS DECIMAL(18,6))  )*100 AS DECIMAL(18,6))
									ELSE
								cast ((1-CAST(REPLACE(CartDetailTemp.Price,'','',''.'') AS DECIMAL(18,6))/Price.Price)*100 AS DECIMAL(18,2))
								end
							end ,0)

							=isnull(CartDetail.SpecialDiscount4,0)
					 WHERE    CartDetailTemp.CustomerID=@CustomerID  and Cartdetail.ID is null   and ISNULL(CartDetailTemp.ProductVariationCode, N'''') ='''' and ISNULL(CartDetailTemp.ProductCode, N'''') <>''''


END


SELECT        0 as ErrorCode, '''' as Error
/* GEREKSİZ (yorum satırına alınmış eski kod): delete from CartDetailTemp where customerID=@CustomerID */
print ''delete''
'
/* GEREKSİZ: Yukarıdaki print ''delete'' debug kalıntısı; sadece bilgi mesajı üretir, silme yapmaz. Etkisi olmadığı için bırakıldı. */

/* Eskiden: exec (@SQL +@SQL1 + @SQL2+@sql3)  -> artık parametreli ve hedef DB'de çalışıyor. */
SET @SQL = @SQL + @SQL1 + @SQL2 + @sql3

exec @ExecProc @SQL,
	N'@CustomerID nvarchar(50)',
	@CustomerID = @CustomerIDStr;

/* GEREKSİZ (yorum satırına alınmış debug kodu): select (@SQL +@SQL1 + @SQL2+@sql3) */
End
GO
