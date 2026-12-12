SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO
/* =====================================================================================
   _FrontProcCart - GÜVENLİK ANALİZİ ÖZETİ
   - Prosedür daha önce sıkılaştırılmış: DBName, LanguageCode, CartID, CartDetailID,
     VariationValueID, ProductOptionIDS, ProductIdList, FilterExpiry, UseCurrencyType,
     CurrencyPriceType ve PriceBy beyaz liste ile doğrulanıyor; ProductNote, SearchText,
     Barcode, CouponCode (Tran 35) ve ProductOptionIDS parametreyle gönderiliyor.
   - Kalan tüm metin birleştirmeleri yeniden tarandı: yalnızca sayısal, GUID veya
     doğrulanmış değerler ekleniyor. Yeni bir SQL injection açığı bulunmadı, kod mantığı
     değiştirilmedi. Dönen sütunlar ve davranış aynı.
   - Bu sürümdeki değişiklik: tüm "--" yorumları "/ * * /" yorumuna çevrildi, dinamik
     SQL metninin içindekiler dahil (çalışma anında yine yorum, davranış aynı), ve notlar eklendi.
   - Yetki (IDOR) notları, düzeltilmedi (çağıran katman kontrol etmeli):
       * Tran 1 ve Tran 8 CartDetail satırını yalnızca ID ile güncelliyor, CustomerID
         filtresi yok. Başka müşterinin sepet satırı değiştirilebilir. Filtre eklemek
         CartAdmin (2^8) senaryolarını bozabileceği için dokunulmadı.
       * Tran 2 cookie sepetini istenen CustomerID'ye taşıyor, sahiplik kontrolü yok.
       * Tran 38 müşterinin tüm sepetine %100 SpecialDiscount4 yazıyor.
   - Sabit kodlanmış veritabanları: _TestShopproMain (BankGlobalMessages, Bank),
     _ShopProMain (_FrontProcPromotion, _ProcCargo), b2bpentist (penti barkod filtresi).
     _TestShopproMain bir test DB adı gibi görünüyor, canlı ortamda kontrol edilmeli.
   - Kullanılmayan parametreler (gereksiz, imza bozulmasın diye bırakıldı):
     @SortExpression @CityID @Desi @OrderNote @ShippingPrice @ShippingTaxRatio
     @ExchangePrice @ExchangePriceToChange @CartName @Checked @BonusTable @CartItems
     @CartIDs @DiscountType @DeliveryDate @LicenceFormID @LittleCart @OrderID @UseGifts
     @ExpiryPeriod @SpecialDiscount @String @RegionID @ProductVariationIDS
     @CustomerExtraDiscount
   - Kullanılmayan değişkenler: @SQL0b @SQL9 @CartAdmin @CustomerGroupIDParam @retval
     @ParmDefinition @ShopproMain @PromotionTypeID_2 (hesaplanıyor ama hiç kullanılmıyor).
   - @CartTotal OUTPUT parametresi prosedür içinde hiç set edilmiyor, hep NULL döner.
     Tran 24'teki iç içe Tran 14 çağrısı bu yüzden CartTotalTemp yedeğine düşüyor.
   ===================================================================================== */
ALTER  PROC [dbo].[_FrontProcCart]


@DBName							SYSNAME,
@Trantype						INT=NULL,
@RowStartIndex					int=1,
@RowEndIndex					int=20,
@SortExpression					nvarchar(100)='ProductCode',
@CartID							nvarchar(1000)=NULL,
@CartDetailID					nvarchar(1000)=NULL,
@CustomerID						UNIQUEIDENTIFIER=NULL,
@CustomerCookieID				UNIQUEIDENTIFIER=null,
@ProductID						INT=NULL,
@ProductVariationID				INT=NULL,
@VariationID					int=NULL,
@Quantity						FLOAT=NULL,
@CampaignID						INT=NULL,
@LanguageCode					VARCHAR(3)=NULL,
@CustomerGroupID				INT=NULL,
@MaxQuantity					INT=NULL,
@CityID							INT=NULL,
@Desi							FLOAT=NULL,
@DeliveryCustomerAddressID		INT=NULL,
@OrderNote						NVARCHAR(MAX)=NULL,
@ShippingCompanyID				INT=NULL,
@Page INT=0,
@ShippingPrice					DECIMAL(18,2)=NULL, 
@ShippingTaxRatio				FLOAT=NULL,
@DiscountRate					FLOAT=NULL,
@PriceBy						NVARCHAR(20)='saleprice',
@CurrencyID						INT=1,
@CurrencyIDToChange				INT=NULL,
@ExchangePrice					DECIMAL(18,2)=NULL,
@ExchangePriceToChange			DECIMAL(18,2)=NULL,
@CartName						NVARCHAR(400)=NULL,
@Checked						BIT=NULL,
@VariationValueID				nvarchar(500)='',
@BonusTable  BonusTableType		READONLY,
@CartTime						INT=0,
@CartItems						NVARCHAR(Max)=NULL,
@CartIDs						NVARCHAR(Max)= '',
@UsePromotion					bit=0,
@HasStockChanged				bit=1,
@IsItCartPromotion				bit=0,
@PromotionID					INT=0,
@ParrentProductVariationID		INT=0,
@PriceID						INT=0,
@DiscountType   				NVARCHAR(1)='A',
@PriceDecimal 					int=2,
@Islogin						int=1,
@ProductNote					nvarchar(250)='',
@CompanyID						int=null ,
@DiscountID						int=0 ,
@DeliveryDate					DATETIME=null,
@LicenceFormID					INT=0,
@ProductOptionIDS				nvarchar(50)='',
@LittleCart						int=0,
@IsBook							int=0,
@CartTimeValue				    INT=0, /* 10080, Toplam 1 hafta bekletiyor */

@OrderID						INT=0,
@UseGifts						bit=1,
@CartType						int=0, /* Eğer 0 ise sepettir , 1 ise tekliftir. */
@ExpiryPeriod					int=0,
@DepotID       					int=NULL,
@SpecialDiscount				FLOAT=0,
@UserAccountID					UNIQUEIDENTIFIER='00000000-0000-0000-0000-000000000000',
@SpecialDiscount4				FLOAT=0,
@SpecialDiscount5				FLOAT=0,
@PromotionTypeID				int=0,
@PromotionTypeID_2				int=0,
@DiscountedPrice				DECIMAL(18,6)=0,
@HasStock int=0,
@String nvarchar(max)='1',
@CouponValue					DECIMAL(18,6)=0,
@CouponChangeID					int=0,
@CouponRatio					DECIMAL(18,6)=0,
@CouponCode					NVARCHAR(250)='',
@CustomerAddressID			int=0,
	
@CustomerIncreaseRate	decimal(18,2)=1,	
@CustomerGroupDiscount	decimal(18,2)=0,	
@24To14 bit =0,

@DiscountOption			Int=0,
@RegionID SMALLINT=0,
@ProductSQLType int=1,
@Active bit=1,
@ProductVariationIDS NVARCHAR(MAX)=null,
@SearchText NVARCHAR(MAX)=null,

@ApplyDiscount bit=null,
@PlatformID int=1,
@FilterExpiry NVARCHAR(20) = '',
@PackageQuantity float=0,
@UseCurrencyType nvarchar(5)='true',
@CurrencyPriceType nvarchar(5)='1',
@CartTotal DECIMAL(18, 2)=null OUTPUT,
@PaymentMethodID int=1,
@PosManagementRatioID INT=Null,
@ParameterProduct int=null,


/*ParamSQL Parametreleri*/
@ParameterOrder bigint=NULL,
@ParameterAdmin bigint=NULL, 
@MaximumOrderQuantity int=NULL,
@DefaultCurrencyID int=NULL,
@TaxInRatio						int=1,

/*Çöp*/
@VariationShow int=0,

@NoTax					bit=0,

/*Company*/
@ParameterCompany int=0,
@CartLimit DECIMAL(18, 2)=null,
@CustomerDiscount1 DECIMAL(18, 2) = 0,
@CustomerDiscount2 DECIMAL(18, 2) = 0,
@CustomerDiscount3 DECIMAL(18, 2) = 0,
@CustomerDiscountID int=0,
@CompanyCurrencyID int=NULL,
@ParameterSoftware int=0,

/*Customer*/
@CustomerDiscount DECIMAL(18, 2) = 0,
@ParameterCustomer int=0,
@CustomerExtraDiscount DECIMAL(18, 2) = 0, /*ender apide n kaldırılmalı İptal edilmeli kullanılmıyor */
@ParameterCustomerGroup int=0,
@PaymentRecordType int = 0,
@Barcode nvarchar(25) = null,
@TotalPrice DECIMAL(18, 2) = 0,
@CurrencyIDFilter INT=0,
@ProductIdList NVARCHAR(MAX) = NULL

AS
DEclare @CompanyExtraDiscount DECIMAL(18, 2) = 0
DECLARE @SQL0a NVARCHAR(MAX)
	DECLARE @SQL0b NVARCHAR(MAX)
	DECLARE @SQL1 NVARCHAR(MAX)
	DECLARE @SQL1a NVARCHAR(MAX)
	DECLARE @SQL1b NVARCHAR(MAX)
	DECLARE @SQL2 NVARCHAR(MAX)
	DECLARE @SQL3 NVARCHAR(MAX)
	DECLARE @SQL4 NVARCHAR(MAX)
	DECLARE @SQL5 NVARCHAR(MAX)
	DECLARE @SQL9 NVARCHAR(MAX)
	DECLARE @SQL22 NVARCHAR(MAX)
	DECLARE @Provacart NVARCHAR(MAX)=''
	set @SQL1a=''
	set @SQL1b=''

	/* @ProductIdList dinamik SQL'e eklendiği için temizlenir */
	SET @ProductIdList = NULLIF(REPLACE(REPLACE(REPLACE(REPLACE(@ProductIdList, ' ', ''), CHAR(9), ''), CHAR(13), ''), CHAR(10), ''), '')

	/* =====================================================================================
	   [SQLi] GİRDİ DOĞRULAMA
	   Dinamik SQL'e metin olarak eklenen tüm string parametreler burada beyaz liste ile
	   doğrulanır. Sayısal / UNIQUEIDENTIFIER tipli parametreler CAST edilerek eklendiği
	   için enjeksiyon taşıyamaz. Serbest metin alanları (@ProductNote, @SearchText,
	   @Barcode, @CouponCode) ise aşağıda sp_executesql parametresi olarak gönderilir.
	   Desen kontrolleri, harf aralıklarının collation'dan etkilenmemesi için BIN collation ile yapılır.
	   ===================================================================================== */
	DECLARE @SecErr NVARCHAR(200) = NULL

	/* Veritabanı adı: yalnızca harf/rakam/alt çizgi ve sunucuda mevcut olmalı */
	IF @DBName IS NULL OR @DBName = N''
	   OR @DBName COLLATE Latin1_General_BIN LIKE N'%[^A-Za-z0-9_]%'
	   OR DB_ID(@DBName) IS NULL
		SET @SecErr = N'Invalid parameter: DBName'

	/* Dil kodu: yalnızca harf */
	ELSE IF @LanguageCode IS NOT NULL AND @LanguageCode COLLATE Latin1_General_BIN LIKE '%[^A-Za-z]%'
		SET @SecErr = N'Invalid parameter: LanguageCode'

	/* CartID: sayı veya virgülle ayrılmış sayı listesi (Trantype 9) ya da -1 */
	ELSE IF @CartID IS NOT NULL AND LTRIM(RTRIM(@CartID)) <> N'-1'
	   AND @CartID COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
		SET @SecErr = N'Invalid parameter: CartID'

	/* CartDetailID: yalnızca sayı */
	ELSE IF @CartDetailID IS NOT NULL AND LTRIM(RTRIM(@CartDetailID)) COLLATE Latin1_General_BIN LIKE N'%[^0-9]%'
		SET @SecErr = N'Invalid parameter: CartDetailID'

	/* VariationValueID / ProductOptionIDS: virgülle ayrılmış sayılar */
	ELSE IF @VariationValueID IS NOT NULL AND @VariationValueID COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
		SET @SecErr = N'Invalid parameter: VariationValueID'
	ELSE IF @ProductOptionIDS IS NOT NULL AND @ProductOptionIDS COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
		SET @SecErr = N'Invalid parameter: ProductOptionIDS'

	/* ProductIdList: virgülle ayrılmış sayılar (boşluklar yukarıda temizlendi) */
	ELSE IF @ProductIdList IS NOT NULL AND @ProductIdList COLLATE Latin1_General_BIN LIKE N'%[^0-9,]%'
		SET @SecErr = N'Invalid parameter: ProductIdList'

	/* FilterExpiry: yalnızca sayı (boş olabilir) */
	ELSE IF @FilterExpiry IS NOT NULL AND @FilterExpiry COLLATE Latin1_General_BIN LIKE N'%[^0-9]%'
		SET @SecErr = N'Invalid parameter: FilterExpiry'

	/* İç içe çağrıya aktarılan basit bayraklar */
	ELSE IF @UseCurrencyType IS NOT NULL AND @UseCurrencyType COLLATE Latin1_General_BIN LIKE N'%[^A-Za-z0-9]%'
		SET @SecErr = N'Invalid parameter: UseCurrencyType'
	ELSE IF @CurrencyPriceType IS NOT NULL AND @CurrencyPriceType COLLATE Latin1_General_BIN LIKE N'%[^A-Za-z0-9]%'
		SET @SecErr = N'Invalid parameter: CurrencyPriceType'

	/* PriceBy kolon adı olarak SQL'e eklendiği için: desen + hedef DB'deki Currency tablosunda gerçekten var mı? */
	ELSE IF @PriceBy IS NOT NULL
	BEGIN
		IF @PriceBy = N'' OR @PriceBy COLLATE Latin1_General_BIN LIKE N'%[^A-Za-z0-9_]%'
			SET @SecErr = N'Invalid parameter: PriceBy'
		ELSE
		BEGIN
			DECLARE @PriceByOk BIT = 0
			DECLARE @PriceByChk NVARCHAR(MAX) =
				N'SELECT @ok = CASE WHEN EXISTS (SELECT 1 FROM ' + QUOTENAME(@DBName) + N'.sys.columns c
				  INNER JOIN ' + QUOTENAME(@DBName) + N'.sys.tables t ON t.object_id = c.object_id
				  WHERE t.name = N''Currency'' AND c.name = @col) THEN 1 ELSE 0 END'
			EXEC sp_executesql @PriceByChk, N'@col SYSNAME, @ok BIT OUTPUT', @col = @PriceBy, @ok = @PriceByOk OUTPUT
			IF ISNULL(@PriceByOk, 0) = 0
				SET @SecErr = N'Invalid parameter: PriceBy'
		END
	END

	IF @SecErr IS NOT NULL
	BEGIN
		SELECT '999' AS ErrorCode, @SecErr AS Error
		RETURN
	END
	/* ========================== [SQLi] GİRDİ DOĞRULAMA SONU ========================== */

	DECLARE @DiscountOptionString NVARCHAR(max)
	DECLARE @DiscountOptionString13 NVARCHAR(600) /* Discount 13 için ayrı yaptım */

	   /*Customer*/
	   
/* ParamSQL ön yükleme: müşteri, firma, grup, indirim ve para birimi bilgileri OUTPUT ile okunur.
   GEREKSİZ: Trantype 34 için prosedürde hiç dal yok. Trantype 36 bu değerleri kullanmıyor.
   Bu iki tipte boşuna 6 sorgu çalışıyor. Davranış değişmesin diye listeden çıkarılmadı.
   @PromotionTypeID_2 sorgusu müşteriye göre filtrelenmiyor (tüm CartDetail tablosu)
   ve sonucu hiçbir yerde kullanılmıyor, gereksiz. */
if @Trantype=6 or @Trantype=8 or @Trantype=14 or @Trantype=24 or @Trantype=34 or @Trantype=36 or @Trantype=240
	Begin

	/*ParamSQL Parametreler*/

				


DECLARE @CartAdmin int=null, @PaymentType int=null,  @CustomerGroupIDParam int=null


	/*ParamSQL BEGIN*/
	/*Parametreler Gönderildikten sonra silinebilir*/

		Declare @ParamSql as nvarchar(max)
		set @ParamSql= 	'USE ' + QUOTENAME(@DBName) + ';

		

	select @NoTax=Cast(IIF(ISNULL(CustomerGroup.NoTax,0)=1 OR ISNULL(Company.NoTax,0)=1,1,0) as bit) ,@ParameterSoftware=ISNULL(Company.ParameterSoftware,0),@ParameterCompany=ISNULL(ParameterCompany,0), 
	/* 
	
	
	Bu bölüm iptal edildi
	@CustomerDiscount=CAST( (1-(1 - (CAST(iif(Customer.CustomerRole=1 and isnull(Customer.ExtraDiscount,0)>0,isnull(Customer.ExtraDiscount,0),isnull(Company.Discount,0)) AS DECIMAL(18, 2)) / 100)) * (1 + (CAST(ISNULL(Customer.IncreaseRate, 0) AS DECIMAL(18, 2)) / 100)) * (1 + (ISNULL(Customer.ExtraIncreaseRate, 0)  / 100)))*100 AS DECIMAL(18, 2))

	Burası alt bayi için liste fiyatı üzerinden fiyat indirimi veya artırımı
	
	
	*/
	@CustomerDiscount=  isnull(Company.Discount,0),
	@ExtraIncreaseRate=  iif(isnull(Company.ExtraIncreaseRate,0)=0,1,1+Cast(Company.ExtraIncreaseRate/100 AS DECIMAL(18, 2))),
	

	
	
	@CompanyExtraDiscount=Company.ExtraDiscount,

@CustomerDiscount1=Company.CustomerDiscount1,@CustomerDiscount2=Company.CustomerDiscount2,@CustomerDiscount3=iif(company.ParameterCompany&power(2,9)<>power(2,9),0,isnull(Company.CustomerDiscount3,0)),@CustomerDiscountID=Company.CustomerDiscountID,@ParameterCustomer=Customer.ParameterCustomer,@ParameterCustomerGroup=Customer.ParameterCustomerGroup,@CompanyCurrencyID=Company.CompanyCurrencyID, @CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0), @CustomerGroupID=customer.CustomerGroupID
	from customer Left join Company on Company.CompanyID=Customer.CompanyID
	inner join CustomerGroup on customer.CustomerGroupID=CustomerGroup.CustomerGroupID
	where Customer.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''

	

		select top 1 @PaymentType=PaymentType from cartdetail where customerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''

		select @ParameterProduct=ParameterProduct from Product where ProductID='''+ CAST(isnull(@ProductID,0) AS NVARCHAR(50)) +'''

		select top 1 @DefaultCurrencyID=CurrencyID from currency where DefaultCurrency=1

		select @PaymentRecordType=RecordType from PaymentMethod where ID = '''+ CAST(isnull(@PaymentMethodID,0) AS NVARCHAR(50))+'''

		select @PromotionTypeID_2=(select top 1 promotions.PromotionTypeId from promotions
		inner join promotiondetail on promotions.promotionID=promotiondetail.promotionID
		inner join cartdetail on cartdetail.productID=promotiondetail.productID  )
		'


	
Declare @ExtraIncreaseRate  decimal(18,2)	

DECLARE 
 @retval1 int
,@retval2 int
,@Retval3 int
,@Retval4 int
,@Retval5 int
,@Retval6 decimal(18,2)
,@Retval7 decimal(18,2)
,@Retval8 decimal(18,2)
,@Retval9 decimal(18,2)
,@Retval10 decimal(18,2)
,@retval11 int
,@Retval12 decimal(18,6)
,@Retval13 decimal(18,6)
,@Retval14 decimal(18,6)
,@Retval17 decimal(18,2)

,@retval30 int
,@retval31 int
,@retval32 int
,@retval33 int
,@retval34 int

		EXEC sp_executesql @ParamSql, 
		N'
		@ParameterCustomer int  OUTPUT,
		@ParameterCompany int  OUTPUT,
		@ParameterSoftware int  OUTPUT,
		@CustomerDiscountID int  OUTPUT,
		@ParameterCustomerGroup int  OUTPUT,
		@CustomerDiscount decimal(18,2)  OUTPUT,
		@CompanyExtraDiscount  decimal(18,2)  OUTPUT,
		@CustomerDiscount1  decimal(18,2)  OUTPUT,
		@CustomerDiscount2  decimal(18,2)  OUTPUT,
		@CustomerDiscount3  decimal(18,2)  OUTPUT,
		@CompanyCurrencyID int OUTPUT,
		@CustomerGroupID  int  OUTPUT,
		@NoTax int OUTPUT,
		@CustomerGroupDiscount  decimal(18,2)  OUTPUT,
		@ExtraIncreaseRate decimal(18,2)  OUTPUT,

		@PaymentType int OUTPUT,
		@ParameterProduct int OUTPUT,
		@DefaultCurrencyID int OUTPUT,
		@PaymentRecordType int OUTPUT,
		@PromotionTypeID_2 int OUTPUT
		',
		@ParameterCustomer =@retval1 OUTPUT,
		@ParameterCompany =@retval2 OUTPUT,
		@ParameterSoftware =@retval3 OUTPUT,
		@CustomerDiscountID=@retval4 OUTPUT,
		@ParameterCustomerGroup=@retval5 OUTPUT,
		@CustomerDiscount=@retval6 OUTPUT,
		@CompanyExtraDiscount=@retval7 OUTPUT,
		@CustomerDiscount1=@retval8 OUTPUT,
		@CustomerDiscount2=@retval9 OUTPUT,
		@CustomerDiscount3=@retval10 OUTPUT,
		@CompanyCurrencyID=@Retval11 OUTPUT,
		@CustomerGroupID=@Retval12 OUTPUT,
		@NoTax=@retval13 OUTPUT,
		@CustomerGroupDiscount=@retval14 OUTPUT,
		@ExtraIncreaseRate=@Retval17 OUTPUT,


		@PaymentType=@retval30 OUTPUT,
		@ParameterProduct=@retval31 OUTPUT,
		@DefaultCurrencyID=@retval32 OUTPUT,
		@PaymentRecordType=@retval33 OUTPUT,
		@PromotionTypeID_2=@retval34 output

		set @ParameterCustomer =isnull(@retval1,0);
		set @ParameterCompany =isnull(@retval2,0);
		set @ParameterSoftware =isnull(@retval3,0);
		set @CustomerDiscountID=isnull(@retval4,0);
		set @ParameterCustomerGroup=isnull(@retval5,0);
		set @CustomerDiscount=isnull(@retval6,0)
		set @CompanyExtraDiscount=isnull(@retval7,0)
		set @CustomerDiscount1=isnull(@retval8,0)
		set @CustomerDiscount2=isnull(@retval9,0)
		set @CustomerDiscount3=isnull(@retval10,0)
		set @CompanyCurrencyID=@Retval11
		set @CustomerGroupID=isnull(@Retval12,1)
		set @NoTax=isnull(@retval13,0)
		set @CustomerGroupDiscount=ISNULL(@retval14,0)
		set @ExtraIncreaseRate=isnull(@retval17,1)


		set @PaymentType=isnull(@retval30,0)
		set @ParameterProduct=isnull(@retval31,0)
		set @DefaultCurrencyID=isnull(@retval32,1)
		set @PaymentRecordType=isnull(@retval33,0)	
		set @PromotionTypeID_2=isnull(@retval34,0)	
	
		
		set @DiscountOptionString=''
		set @DiscountOptionString13=''
if  @ParameterAdmin&power(2,29)=  POWER(2,29)
Begin
set @DiscountOptionString= '  isnull(CompanyBrandProduct.ParameterID,0)&1<>1 or  ' /* False yaprak ürün bazındaki kampyalar pasif oluyor */
End
/* Sabit Fiyat indirimi kullanma */

/* Ürün kartında Sabit fiyat, indirim oranı ve diğer indirimler aktif olsun*/

IF ISNULL(@CompanyExtraDiscount,0)>0 /* alt bay ise discount12 hariç diğerleri sıfır olsun*/
  set @DiscountOptionString=' 1=1 '

else if CAST(@DiscountOption AS NVARCHAR)=0 or CAST(@DiscountOption AS NVARCHAR)=5
Begin
set @DiscountOptionString = '   ((ISNULL(Price.PriceValue,0)>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')) or (ISNULL(Price.PriceRatio,0)>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033''))
  '

IF @DBName <> 'b2byolhanendustri' /* çarpraz iskontoyu eziyordu. geçici çözüm. çalışma mantığına göre parametre eklenebilir. ismail&esra */
        set @DiscountOptionString += ' or isnull(Price.CompanyID,0)>0 '

set @DiscountOptionString += ')  '   /* dış parantezi kapat */

set @DiscountOptionString13 = ' not '
End
else if CAST(@DiscountOption AS NVARCHAR)=1
Begin
set @DiscountOptionString='1<>1  ' 
End
else if CAST(@DiscountOption AS NVARCHAR)=2 and @ParameterSoftware<>0
Begin
set @DiscountOptionString = 'isnull(Discount.Discount1,0)=0  '
set @DiscountOptionString13 = 'not ' /* ferit ekledi discountoption  2 olduğunda ve çapraz iskonto 0dan büyük olduğunda fiyat indirimini 0 yapması için (ahi ottoman için) */
End
else if CAST(@DiscountOption AS NVARCHAR)=3 /* Y3k Price Ratio indirimlerinde diğer iskontolarda çalışsın istiyor.*/
Begin
set @DiscountOptionString = ' isnull(Price.PriceRatio,0)=0   '

End
else if CAST(@DiscountOption AS NVARCHAR)=4 /* Aksay pricevalue ve  Price Ratio aynı anda girilince Privavalue, sadece priceRatio girilince PriceRatio çalışsın..*/
Begin
set @DiscountOptionString = ' ISNULL(Price.PriceValue, 0) > 0   '
End
else
set @DiscountOptionString=' 1=1 '
if @ParameterCompany&POWER(2,12)=POWER(2,12) /*mustafa promosyonlar parametrik olarak 2,12ye bağlandı. eğer promosyon kullanan bir müşteri ise ve promosyon tipi 2(sabit fiyat) ise discountları sıfırlıyor*/
Begin
	set @DiscountOptionString += ' OR (cartdetail.PromotionTypeID_ in(2,4,6,7))  '
	/* set @DiscountOptionString += ' OR (PromotionTypeID in (2,4))  ' */
End



		set @DiscountOptionString+=' or (ISNULL(CartDetail.PriceValue,0)>0 or 1<>1) '		

	If @ParameterCompany&1=1 
Begin
set @DiscountOptionString=' 1=1' 
set @DiscountOptionString13 = ''/* Kampanya İndirminden Yararlanmasın */
End

		/* GEREKSİZ: aynı OR koşulu yukarıda zaten eklendi, ikinci ekleme sonucu değiştirmez. */
		set @DiscountOptionString+=' or (ISNULL(CartDetail.PriceValue,0)>0 or 1<>1) '	

		if @PlatformID&2=2 and @CompanyID=0 /* sincanlı demek login olmuş */

			set @ParameterSoftware=0

	

	
	/*ParamSQL END*/
End
DECLARE @SQLURUN NVARCHAR(MAX)

/* Kullanılıyor */
/* TRANTYPE 1: Sepet satırının (CartDetail.ID=@CartID) ürün notunu günceller. Sonuç seti döndürmez.
   Parametreli. Not: CustomerID filtresi yok (IDOR). */
IF @Trantype=1 /* Product Note Güncelleniyor */
BEGIN
	/* [SQLi] ProductNote artık parametre olarak gönderiliyor */
	IF @ProductNote IS NOT NULL AND @CartID IS NOT NULL
	BEGIN
		DECLARE @T1_CartDetailID INT = TRY_CAST(LTRIM(RTRIM(@CartID)) AS INT)
		DECLARE @T1_ProductNote NVARCHAR(250) = CAST(@ProductNote AS NVARCHAR(250))

		SET @SQL1 = N'USE ' + QUOTENAME(@DBName) + N';
		UPDATE CartDetail SET ProductNote = @p_ProductNote WHERE ID = @p_CartDetailID;'

		EXEC sp_executesql @SQL1,
			N'@p_ProductNote NVARCHAR(250), @p_CartDetailID INT',
			@p_ProductNote = @T1_ProductNote,
			@p_CartDetailID = @T1_CartDetailID
	END
END

/* TRANTYPE 2: Üye olmadan sepete atılan ürünleri (cookie CustomerID) giriş yapan müşteriye taşır.
   Aynı varyasyonlar müşteride varsa silinir, Cart ve CartDetail sahipliği değiştirilir,
   PriceID müşterinin grubuna göre yeniden atanır. Yalnızca GUID eklendiği için güvenli. */
IF @Trantype=2 /* CustomerID Güncelleniyor Cookiedki id güncelleniyor - üye olmadan sepete atan B2C ler için geçerli */
BEGIN
SELECT @SQL1 ='USE ' + QUOTENAME(@DBName) + ';

IF('''+CAST(@CustomerID AS NVARCHAR(50))+'''<>'''+CAST(@CustomerCookieID AS NVARCHAR(50))+''')
begin
delete from cartdetail  where customerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''and productvariationID in (select productvariationID  from cartdetail (nolock) where customerID='''+CAST(@CustomerCookieID AS NVARCHAR(50))+''')
end
 
UPDATE Cart SET CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' WHERE CustomerID='''+CAST(@CustomerCookieID AS NVARCHAR(50))+'''
UPDATE CartDetail SET CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' WHERE CustomerID='''+CAST(@CustomerCookieID AS NVARCHAR(50))+'''
update cartdetail set cartdetail.priceID=Price.PriceID FROM            CartDetail (nolock) INNER JOIN
                         Price (nolock) ON CartDetail.ProductVariationID = Price.ProductVariationID INNER JOIN
                         Customer (nolock) ON Price.CustomerGroupID = Customer.CustomerGroupID
 where Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''  and iif(isnull(price.minquantity,0)=0,0,price.minquantity) <=CartDetail.Quantity and iif(isnull(price.maxquantity,0)=0,1000000000,price.maxquantity)>=CartDetail.Quantity


'
exec (@SQL1)
END


/* TRANTYPE 5: Eski sepet listeleme. Ürün, fiyat, kur, vergi ve promosyon fiyatı ile satır listesi,
   @CartID verilirse sepet adı da döner. @UsePromotion=1 ise promosyon ve hediye listeleri de döner.
   @LanguageCode veya @PriceBy NULL ise birleştirilen SQL NULL olur ve hiçbir şey dönmez (orijinal davranış). */
IF @Trantype=5
BEGIN

SELECT @SQL1 ='
 USE ' + QUOTENAME(@DBName) + '; 
 
declare @CustomerDiscount float=0
declare @NoTax bit=0
declare @CustomerGroupDiscount float=0
declare @CustomerGroupID int=0

'
SELECT @SQL1 +='
select @CustomerGroupID=CustomerGroup.CustomerGroupID, @CustomerDiscount=iif(Customer.CustomerRole=1,0,isnull(Company.Discount,0))   ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0),@NoTax=isnull(CustomerGroup.NoTax,0) from  Customer with (nolock)
inner join Company with (nolock) on Company.CompanyCode=Customer.CustomerCode
inner join  CustomerGroup with (nolock) ON Customer.CustomerGroupID = CustomerGroup.CustomerGroupID 
 where Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''''

SELECT @SQL1 += 
	'
	
	SELECT *, cast(FixedPurchaseCount*UnitPrice*(TaxRatio)/100 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))  as UnitTaxPrice,cast(FixedPurchaseCount*Quantity*UnitPrice AS DECIMAL(18,2)) as SubTotalPrice, cast(FixedPurchaseCount*Quantity*UnitPrice*(TaxRatio)/100 AS DECIMAL(18,2))   as SubTaxPrice,
	cast(FixedPurchaseCount*Quantity*UnitPrice*(1+(TaxRatio)/100) AS DECIMAL(18,2)) as  TotalPrice
	 FROM (
	SELECT distinct Currency.CurrencyCode,isnull(Product.PackageQuantity,1) as PackageQuantity, iif(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iif(Product.FixedPurchaseCount=0,1,iif(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1)))) as FixedPurchaseCount, Product.ManufacturerPartNumber,Product.ProductID,Product.ProductHeight*Product.ProductWidth*Product.ProductDepth*CartDetail.Quantity AS DimensionalWeight,  CartDetail.promotionID, CartDetail.IsItCartPromotion,
	Product.ByDesi,	Price.PriceID, 
	CartDetail.ExpiryDate,CartDetail.ID as CartID,  CartDetail.ProductVariationID,
	iif(@NoTax=1,0,Product.TaxRatio) as TaxRatio, Product.ProductDesi*CartDetail.Quantity AS ProductDesi,PackageLanguage.PackageName  as PackageName,
	Product.ProductCode,Product.ProductWeight,ProductVolume,Product.ProductWidth,Product.ProductHeight,Product.ProductDepth,
	CartDetail.Quantity,CartDetail.ProductNote,
	Price.PriceChangeID, ISNULL(Price.PriceValue,0) AS PriceValue,	CAST(ISNULL(Price.Price,0)*(Product.TaxRatio+100)/100 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) AS NormalPrice,
ProductLanguage.ProductName + '' '' + isnull(dbo.FnVariationValuesCombined('''+CAST(@LanguageCode AS NVARCHAR(10))+''',ProductVariation.ProductVariationID),'''') as ProductName,Product.Sale,
	'
	
	SELECT @SQL1a ='''Product/StoreWideThumbnail/'' + Product.ImageUrl  as ImageUrl,  


CASE isnull(Language.CartCurrencyID,0) 
 when 0 then Currency.'+@PriceBy+'
 else CurrencyToChange.'+@PriceBy+'
END AS ExchangePrice,

CASE isnull(Language.CartCurrencyID,0) 
 when 0 then Currency.CurrencyToken
 else CurrencyToChange.CurrencyToken
END AS CurrencyTokenChanged,
  
  CASE isnull(Language.CartCurrencyID,0) 
 when 0 then Currency.CurrencyCode
 else CurrencyToChange.CurrencyCode
END AS CurrencyCodeChanged,

  CASE WHEN ISNULL(Language.CartCurrencyID,0) =0 THEN     

	
	 CAST(ISNULL(Price.Price,0)*(iif(@NoTax=1,0,Product.TaxRatio)+100)/100 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))   
	
		
ELSE

		 CAST((Currency.'+@PriceBy+' /CurrencyToChange.'+@PriceBy+' *ISNULL(Price.Price,0)*(iif(@NoTax=1,0,Product.TaxRatio)+100)/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))    

   
END AS ActualPrice,
                
'

SELECT @SQL1b ='
case ISNULL(tblPromotion.PromotionPrice,0)
When 0 then

CASE WHEN  ISNULL(Language.CartCurrencyID,0) =0  THEN  
 CASE
	WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.3000'') THEN
		CAST(ISNULL(iif(isnull(Price.PriceValue,0)=0,Price.Price,isnull(Price.PriceValue,0)),0)*((100-ISNULL(Price.PriceRatio,0))/100) * ( 1- ISNULL(@CustomerDiscount,0)/100) * ( 1- @CustomerGroupDiscount/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))  
   ELSE
	 	CAST(ISNULL(Price.Price,0)* ( 1- ISNULL(@CustomerDiscount,0)/100) * ( 1- @CustomerGroupDiscount/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))  
		end
ELSE
	CASE
	WHEN GETDATE()  BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceEndDate, ''01.01.3000'') THEN
	 
	  CAST(cast(Currency.saleprice as decimal(18,6)) /CurrencyToChange.saleprice *ISNULL(iif(isnull(Price.PriceValue,0)=0,Price.Price,isnull(Price.PriceValue,0)),0)*((100-ISNULL(Price.PriceRatio,0))/100) * ( 1- ISNULL(@CustomerDiscount,0)/100)* ( 1- @CustomerGroupDiscount/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))   
	  ELSE
	 	CAST(cast(Currency.saleprice as decimal(18,6)) /CurrencyToChange.saleprice *ISNULL(Price.Price,0) * ( 1- ISNULL(@CustomerDiscount,0)/100)* ( 1- @CustomerGroupDiscount/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))   
		end
END 
else tblPromotion.PromotionPrice 
END
AS UnitPrice,'



	SELECT @SQL2 =''
SELECT @SQL3 =''
	
SELECT @SQL3 +='	
	 StockTypeLanguage.Name AS StockTypeName
	
	FROM Currency  AS CurrencyToChange (nolock) right JOIN
	Language with (nolock) ON CurrencyToChange.CurrencyID = Language.CartCurrencyID RIGHT OUTER JOIN
	Currency (nolock) INNER JOIN
	Product with (nolock) ON Currency.CurrencyID = Product.CurrencyID
	LEFT JOIN PackageLanguage with (nolock) ON PackageLanguage.PackageID=Product.ProductID
	  INNER JOIN
	ProductLanguage with (nolock) ON Product.ProductID = ProductLanguage.ProductID ON Language.Code = ProductLanguage.LanguageCode LEFT OUTER JOIN
	ProductImages with (nolock) ON Product.ProductID=ProductImages.ProductID 	AND ProductImages.Active=1 AND ProductImages.UseAsThumbnail=1 LEFT OUTER JOIN
	StockTypeLanguage with (nolock) ON Product.StockTypeID = StockTypeLanguage.StockTypeID 
	AND StockTypeLanguage.LanguageCode='''+@LanguageCode+''' LEFT OUTER JOIN
	CartDetail with (nolock) ON CartDetail.ProductID=Product.ProductID INNER JOIN 
	ProductVariation with (nolock) ON ProductVariation.ProductVariationID = CartDetail.ProductVariationID LEFT OUTER JOIN
	Brand with (nolock) ON Product.BrandID=Brand.BrandID LEFT OUTER JOIN '

	SELECT @SQL4 =
	'Customer with (nolock) ON CartDetail.CustomerID = Customer.CustomerID  LEFT JOIN 
	Price (nolock) ON CartDetail.ProductVariationID=Price.ProductVariationID AND Price.CustomerGroupID=@CustomerGroupID
	
                    '
	IF @CartID IS NOT NULL and  @CartID<>0
	SET @SQL4+= ' INNER JOIN 
	(	select ID,CustomerID,null as productID from cart (nolock)
		union all
		select cartID,CustomerID,productID from CartDetail (nolock)
		where CartID not in (select ID from Cart (nolock))
	) Cart ON Cart.ID = CartDetail.CartID and Cart.CustomerID = CartDetail.CustomerID and Cart.productID=CartDetail.ProductID '

	SET @SQL4+=
	' LEFT OUTER JOIN 	(SELECT    distinct Promotions.PromotionID, PromotionalGiftIDs.PromotionalGiftIDs, 
				CASE ISNULL(Promotions.PromotionTypeID,-1)    
			WHEN 1 THEN CAST(ISNULL(Price.Price,0)*(iif(@NoTax=1,0,Product.TaxRatio)+100)/100*(100-ISNULL(Promotions.PromotionValue,0))/100 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))   
			WHEN 2 THEN CAST(ISNULL(Promotions.PromotionValue,0) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))   
			ELSE CAST((ISNULL(Price.Price,0)*(iif(@NoTax=1,0,Product.TaxRatio)+100)/100) AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))    
		END
 AS PromotionPrice,
			 Promotions.PromotionValue,ProductVariation.ProductVariationID,
			ProductLanguage.ProductName,PromotionTypeID
FROM         CartDetail with (nolock) Right JOIN PromotionalProductIDs ON CartDetail.ProductID = PromotionalProductIDs.PromotionalProductIDs
                        INNER JOIN Promotions with (nolock) ON PromotionalProductIDs.PromotionID = Promotions.PromotionID
                        INNER JOIN PromotionalGiftIDs with (nolock) ON PromotionalGiftIDs.PromotionID = Promotions.PromotionID
                        inner join Product with (nolock) on Product.ProductID = PromotionalGiftIDs.PromotionalGiftIDs
                        inner join ProductLanguage with (nolock) on ProductLanguage.ProductID = Product.ProductID and ProductLanguage.LanguageCode = '''+@LanguageCode+'''
                        inner join ProductVariation with (nolock) on ProductVariation.ProductID = Product.ProductID and ProductVariation.VariationID = 0
                        inner join Price with (nolock) on Price.ProductVariationID = ProductVariation.ProductVariationID
           WHERE   (Promotions.Active = 1) AND (Promotions.Deleted = 0)
AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.3000'') and 300 > Promotions.PriceLimit
and  not Promotions.PromotionID in (            
(SELECT    Promotions.PromotionID
FROM         CartDetail with (nolock) Right JOIN PromotionalProductIDs with (nolock) ON CartDetail.ProductID = PromotionalProductIDs.PromotionalProductIDs
                        INNER JOIN Promotions with (nolock) ON PromotionalProductIDs.PromotionID = Promotions.PromotionID
                      
WHERE   (Promotions.Active = 1) AND (Promotions.Deleted = 0)
AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.3000'') and 300 > Promotions.PriceLimit
and CartDetail.ProductID is null and ForcedGetAll=1)))  as tblPromotion  ON CartDetail.ProductVariationID=tblPromotion.ProductVariationID and not CartDetail.PromotionID<>0 '

	SET @SQL4+=' WHERE Product.Deleted=0  
	AND CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
	AND Language.Code='''+@LanguageCode+''''


				
		IF @CartID IS NOT NULL and  @CartID<>0
		SET @SQL4+= ' AND CartDetail.CartID='+CAST(@CartID AS NVARCHAR(50))+' SELECT CartName FROM Cart with (nolock) WHERE ID='+CAST(@CartID AS NVARCHAR(50))+''
	ELSE
			SET @SQL4+=' AND   isnull(CartDetail.CartID,0)=0  '
	

	
	SET @SQL4+='  ) as TblCart Order By ProductCode, ProductName'

SET @SQL5 = ' '
		if @UsePromotion =	1
		begin
			SET @SQL5 += ' 
			USE ' + QUOTENAME(@DBName) + '
		SELECT DISTINCT Promotions.PromotionID, CartDetail.ProductID ,Promotions.MinQuantityToBeTaken,PromotionValue, Promotions.PromotionTypeID
		FROM         CartDetail with (nolock) INNER JOIN
		ProductCategory with (nolock) ON CartDetail.ProductID = ProductCategory.ProductID AND CartDetail.CustomerID = '''+CAST(@CustomerID AS NVARCHAR(50))+''' INNER JOIN
		Product with (nolock) ON CartDetail.ProductID = Product.ProductID
		INNER JOIN ProductVariation with (nolock) ON ProductVariation.ProductID=Product.ProductID AND ProductVariation.VariationID=0
		INNER JOIN Price with (nolock) ON ProductVariation.ProductVariationID=Price.ProductVariationID
		 INNER JOIN
		Promotions with (nolock) ON CartDetail.PromotionID = Promotions.PromotionID LEFT OUTER JOIN
		Category with (nolock) ON ProductCategory.CategoryID = Category.CategoryID
		WHERE   ((Product.BrandID=Promotions.BrandID) or  (CartDetail.ProductID LIKE '''' + CAST(Promotions.PromotionalProductIDs AS nvarchar(MAX)) + ''%'') AND (ISNULL(Promotions.PromotionalProductIDs, '''') <> '''') or
		(Category.CategoryPath LIKE ''%'' + CAST(Promotions.CategoryID AS nvarchar(MAX)) + ''%'') AND (ISNULL(Promotions.CategoryID, 0) <> 0)
		)  and not Promotions.PromotionID is null              and (Promotions.Active = 1) AND (Promotions.Deleted = 0)  AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.3000'') and Price.Price > Promotions.PriceLimit    
  and 
  Promotions.MinQuantityToBeTaken<=(select  Sum(Quantity) from CartDetail with (nolock) where CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and isnull(PromotionID,0)<>0)
  and   not CartDetail.PromotionID in ( SELECT    Promotions.PromotionID  FROM         CartDetail with (nolock) right JOIN PromotionalProductIDs with (nolock) ON CartDetail.ProductID = PromotionalProductIDs.PromotionalProductIDs                          INNER JOIN Promotions with (nolock) ON PromotionalProductIDs.PromotionID = Promotions.PromotionID                          WHERE    CartDetail.ProductID is null and ForcedGetAll=1
)' 
SET @SQL5+='/* Alta taraf Sepet hediyelerini getiriyor */
SELECT DISTINCT Promotions.PriceLimit,(cast(Product.ProductID as nvarchar(max)) + cast(''@'' as nvarchar)+ cast(ProductVariation.ProductvariationID as nvarchar(max))+ cast(''@'' as nvarchar)+ cast(Promotions.PromotionID as nvarchar(max))) as IDs, ProductLanguage.ProductName, CAST(ISNULL(Price.Price,0) AS DECIMAL(18,2)) as Price ,Price.RetailPrice,Product.ImageUrl,Promotions.PromotionTypeID,Promotions.PromotionValue, Promotions.MinQuantityToBeTaken
FROM         PromotionalGiftIDs with (nolock) INNER JOIN
                      Promotions with (nolock) ON PromotionalGiftIDs.PromotionID = Promotions.PromotionID INNER JOIN
                      Product with (nolock) ON PromotionalGiftIDs.PromotionalGiftIDs = Product.ProductID
					   INNER JOIN ProductVariation with (nolock) ON ProductVariation.ProductID=Product.ProductID AND ProductVariation.VariationID=0
					   INNER JOIN Price with (nolock) ON ProductVariation.ProductVariationID=Price.ProductVariationID
					  INNER JOIN
					  ProductLanguage with (nolock) on ProductLanguage.ProductID=Product.ProductID AND ProductLanguage.LanguageCode='''+@LanguageCode+'''
                      INNER JOIN
                         CartDetail with (nolock) INNER JOIN
                         Customer with (nolock) ON Customer.CustomerID = CartDetail.CustomerID INNER JOIN
                         CustomerGroup with (nolock) ON Customer.CustomerGroupID = CustomerGroup.CustomerGroupID ON 
                         Price.CustomerGroupID = CustomerGroup.CustomerGroupID
                      where  (Promotions.Active = 1) AND (Promotions.Deleted = 0)  AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.3000'') and PromotionCategoryID = 0 and CartDetail.CustomerID = '''+CAST(@CustomerID AS NVARCHAR(50))+''' and  Promotions.MinQuantityToBeTaken<=(select  Sum(Quantity) from CartDetail where CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and isnull(PromotionID,0)=0)
                      and CartDetail.CustomerID = '''+CAST(@CustomerID AS NVARCHAR(50))+''' order by Price

					  select top 1 * from Promotions with (nolock) where  (Promotions.Active = 1) AND (Promotions.Deleted = 0) /* Burasını sepete bazında indirim için */
AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.3000'') and PromotionCategoryID = 0 and    PromotionCategoryID=0

                      '
	
		end
	
	exec (@SQL1+@SQL1a+@SQL1b+@SQL2+@SQL3+@SQL4+@SQL5)
	/* select (@SQL1+@SQL1a+@SQL1b+@SQL2+@SQL3+@SQL4+@SQL5) */
	END /* buffer kaldırıldı 20.10.2015 (Ersin) */

/* Kullanılıyor */
/* TRANTYPE 6: Sepete ürün ekleme. Barkoddan ürün bulma, bölge/depo engeli, stok, MaxOrder,
   min/max adet ve PriceID kontrolleri yapılır. Aynı satır varsa adet artırılır, yoksa INSERT.
   Promosyon tipi 3 (mal fazlası) varsa hediye satırı eklenir. Dönen: ErrorCode, Error.
   TRANTYPE 8: Sepet satırının (CartDetail.ID=@CartID) adedini, notunu ve fiyatını günceller,
   paket adedi kontrolü yapar. Dönen: ErrorCode, Error.
   Notlar (davranış korunsun diye düzeltilmedi):
   - @CampaignID veya @VariationID NULL gelirse birleştirilen SQL NULL olur ve sessizce hiçbir şey yapmaz.
   - @FilterExpiry varsayılanı boş (''). Bu durumda INSERT içindeki iif(...,) sözdizimi hatası verir
     ve Tran 6/8'in tüm batch'i çalışmaz (test edildi). Uygulama her zaman '0' veya '1' göndermeli.
   - CAST(@CompanyCurrencyID AS NVARCHAR(2)) 99'dan büyük değerde '*' olur.
     CAST(@PriceDecimal AS NVARCHAR(1)) 9'dan büyük değerde '*' olur (sözdizimi hatası).
   - Tran 8 CustomerID filtresi olmadan ID ile güncelliyor (IDOR). */
	 IF @Trantype=6 or @Trantype=8
BEGIN
if @UserAccountID is null
		set @UserAccountID	= '00000000-0000-0000-0000-000000000000'

if @Barcode is not null
BEGIN
	/* [SQLi] Barkod metin olarak birleştirilmiyor, @p_Barcode parametresi ile gönderiliyor */
	DECLARE @BarcodeSQL as nvarchar(max)
		SET @BarcodeSQL = 'USE ' + QUOTENAME(@DBName) + ';
		select top 1 @ProductID=ProductID, @PriceID=PriceID
		from Price (nolock)
		where ProductID = (
			select top 1 ProductID
			from ProductVariation (nolock)
			where Barcode = @p_Barcode
			)
			and CustomerGroupID = (
				select CustomerGroupID
				from customer (nolock)
				where CustomerID = @p_CustomerID
				)
		';

		SET @BarcodeSQL += 'select top 1 @ProductVariationID=ProductVariationID,
		@VariationValueID = CONCAT(VariationValueID1, '','', VariationValueID2)
		from ProductVariation (nolock)
		where Barcode = @p_Barcode
		'
		if @VariationShow <> 0
		SET @BarcodeSQL += '
		and VariationID <> 0
		';

		/* select @BarcodeSQL */

		SET @BarcodeSQL += 'select top 1 @CustomerAddressID=CustomerAddressID
		from CustomerAddress (nolock)
		where CompanyID = @p_CompanyID
		';

		/* select @BarcodeSQL */

	DECLARE @ProductIDValue INT;
	DECLARE @PriceIDValue INT;
	DECLARE @ProductVariationIDValue INT;
	DECLARE @VariationValueID1Value NVARCHAR(MAX);
	DECLARE @CustomerAddressIDValue NVARCHAR(50);

	EXEC sp_executesql @BarcodeSQL,
		N'@p_Barcode NVARCHAR(25), @p_CustomerID UNIQUEIDENTIFIER, @p_CompanyID INT, @ProductID INT OUTPUT, @PriceID INT OUTPUT, @ProductVariationID INT OUTPUT, @VariationValueID NVARCHAR(MAX) OUTPUT, @CustomerAddressID NVARCHAR(50) OUTPUT',
		@p_Barcode = @Barcode,
		@p_CustomerID = @CustomerID,
		@p_CompanyID = @CompanyID,
		@ProductID = @ProductIDValue OUTPUT,
		@PriceID = @PriceIDValue OUTPUT,
		@ProductVariationID = @ProductVariationIDValue OUTPUT,
		@VariationValueID = @VariationValueID1Value OUTPUT,
		@CustomerAddressID = @CustomerAddressIDValue OUTPUT;

	SET @ProductID = @ProductIDValue;
	SET @PriceID = @PriceIDValue;
	SET @ProductVariationID = @ProductVariationIDValue;
	SET @VariationValueID = @VariationValueID1Value;
	SET @CustomerAddressID = @CustomerAddressIDValue;

	/* [SQLi] Veritabanından gelen VariationValueID de SQL'e eklendiği için tekrar doğrulanır */
	IF @VariationValueID IS NOT NULL AND @VariationValueID COLLATE Latin1_General_BIN LIKE N'%[^0-9, ]%'
		SET @VariationValueID = ''

	IF ISNULL(CAST(@ProductID AS NVARCHAR),'0')='0' and ISNULL(CAST(@PriceID AS NVARCHAR),'0')='0'
		BEGIN
			declare @Noproduct nvarchar(50)='NoProductFound'

			SELECT '999' as ErrorCode, Description AS Error
			FROM _TestShopproMain.dbo.BankGlobalMessages with (nolock)
			WHERE Code = @Noproduct AND LanguageCode = @LanguageCode
		RETURN
	END
END

if(@ParameterAdmin&power(2,10)=  POWER(2,10)) /*ferit ekledi bölge bazı depo gösterimi için (b2bozman)*/
				begin
				DECLARE @RegionBaseCartSQL as nvarchar(max)

				SET @RegionBaseCartSQL = 'USE ' + QUOTENAME(@DBName) + '; 
				
				select top 1 @RegionCompanyID=CompanyID from Company where RegionID in 
				(SELECT CAST(value AS int) FROM STRING_SPLIT((SELECT TOP 1 RegionID FROM Depot WHERE DepotID = '+ CAST(ISNULL(@depotID,0) AS NVARCHAR)+'), '',''))  
				
				and CompanyID = ''' + CAST(@CompanyID AS NVARCHAR(50)) + '''
				
				select top 1 @RegionDepotID=isnull(DepotID,0) from Depot where DepotID = '+ CAST(ISNULL(@depotID,0) AS NVARCHAR)+' and isnull(Depot.ParameterDepot, 0)&16=16
				'

				DECLARE @RegionCompanyID INT;
				DECLARE @RegionDepotID INT;
				EXEC sp_executesql @RegionBaseCartSQL,
		N'@RegionCompanyID INT OUTPUT, @RegionDepotID INT OUTPUT',
		@RegionCompanyID = @RegionCompanyID OUTPUT,
		@RegionDepotID = @RegionDepotID Output

		if(@RegionDepotID is null)
		begin
		set @RegionDepotID =0
		end
		if(ISNULL(CAST(@RegionCompanyID AS NVARCHAR),'0')='0' or CAST(@RegionDepotID AS NVARCHAR)=CAST(isnull(@depotID,0) AS NVARCHAR) )
		begin
		if(@UserAccountID='00000000-0000-0000-0000-000000000000' or CAST(@RegionDepotID AS NVARCHAR)=CAST(isnull(@depotID,0) AS NVARCHAR))
		begin
		SELECT '999' as ErrorCode, Description AS Error
			FROM _TestShopproMain.dbo.BankGlobalMessages with (nolock)
			WHERE Code = 'DepotOrderBlocked' AND LanguageCode = @LanguageCode
			return
		end
		end
end
		
		/*
		Hasstock
		-0 Stok takibi yapma. Tüm Ürünleri stokta var olarak göster
		-1 Stok Takibi yap. Stokta olmayan ürünlerde siparişe izin verme
		-2 Stok Takibi yap. Stokta olmayan ürünlerde siparişe izin ver
		-3 Stok Takibi yap. Sepete eklenen ürün stokta miktarından az ise, Uyarı vererek onay iste
		-4 Ayarlardaki parametre devre dışı klasın. Ürün kartındaki Stok Takibi Yap/Yapma paremetresi devreye girsin

		*/

SET @PriceID = ISNULL(@PriceID,0)
/* IF(@PriceID = 0) */
/* SELECT 'PriceID Can Not Be Null' as ErrorCode, '999' AS Error */

DECLARE @Counter int
DECLARE @value1 as nvarchar(20)
DECLARE @value2 as nvarchar(20)
DECLARE @value3 as nvarchar(20)
DECLARE @value4 as nvarchar(20)
DECLARE @value5 as nvarchar(20)
DECLARE @SqlString as nvarchar(500)=''
DECLARE @StrCounter as nvarchar(500)=''

IF ISNULL(CAST(@ProductVariationID AS NVARCHAR),'0')='0' and ISNULL(CAST(@ProductID AS NVARCHAR),'0')='0'
BEGIN

 SELECT        '999' as ErrorCode, 'ProductID or ProductVariationID can not be zero 'AS Error
 REturn
 END
	SET @SQL1=' use '+QUOTENAME(@DBName)+';

	
				Declare @ErrorCode nvarchar(300)
				DECLARE @ProductVariationID INT 
				 SET @ProductVariationID='+CAST(@ProductVariationID AS NVARCHAR)+'
			
				 '
				
		IF @UserAccountID<>'00000000-0000-0000-0000-000000000000' and (CAST(isnull(@SpecialDiscount4,0) AS float)<>0 or CAST(isnull(@SpecialDiscount5,0) AS float)<>0   )
        select @SQL1 +='
		
        if exists(select SpecialDiscount from useraccount where 
		UserAccountID='''+ CAST(@UserAccountID AS NVARCHAR(50)) +''' 
		and (SpecialDiscount<'+ CAST(isnull(@SpecialDiscount4,0) AS NVARCHAR)+' or SpecialDiscount<'+ CAST(isnull(@SpecialDiscount5,0) AS NVARCHAR)+'  )
		and ISNULL(SpecialDiscount,0)>0)
        Begin
 
        (SELECT      Code as ErrorCode, Description AS Error
        FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
        WHERE        (Code = ''UserAccountDiscountLimit'') AND (LanguageCode = '''+@LanguageCode+'''))
        Return
        End
        '

		if @PackageQuantity<>0
		BEGIN
			if cast(@Quantity as decimal(18,2))%cast(@PackageQuantity as decimal(18,2))  <>0
			begin
			/* select cast(@PackageQuantity as int),cast(@Quantity as int),cast(@PackageQuantity as int) % cast(@Quantity as int) */
				SELECT Code as ErrorCode, replace(Description,'@',CAST(@PackageQuantity as nvarchar(300))) AS Error FROM _TestShopproMain.dbo.BankGlobalMessages with (nolock) WHERE (Code = 'PackageQuantity') AND (LanguageCode = @LanguageCode)
				return
			end
		END

		IF  @CartID Is NULL SELECT @CartID=0

		
		

		
		SET @SQL1+= 
'			
Declare @MaxOrder float =Null


Declare @CartQuantity float =0


  select top 1 @MaxOrder=isnull(Product.MaxOrder,0),@CartQuantity=ISNULL(CartQuantity,0)
  from 	ProductVariation with (nolock) Left join 	CartDetail with (nolock) on  ProductVariation.ProductVariationID=CartDetail.ProductVariationID
			INNER JOIN  Product with (nolock) ON Product.ProductID = ProductVariation.ProductID '
			/* Depot Gizleme */
			IF @ParameterAdmin&power(2,22)=  POWER(2,22) 
			begin
				SET @SQL1+= 'INNER JOIN (select Stock.ProductID, '
				
	
					SET @SQL1+= 'sum(isnull(StockNumber,0)) as StockNumber,sum(isnull(StockNumberBuffer,0)) as StockNumberBuffer,Stock.ProductVariationID  '
			
				
				SET @SQL1+= 'from Stock with (nolock)
							 inner join Depot with (nolock) on stock.depotID=Depot.DepotID and Depot.Active=1 and isnull(Depot.ParameterDepot,0)&2!=2'
				/* Depot Gizleme */
				IF @ParameterAdmin&power(2,22)=  POWER(2,22) and not CAST(@CompanyID AS NVARCHAR(50)) is null
					BEGIN
						SET @SQL1+= 'LEFT JOIN CompanyBrand with (nolock) ON CompanyBrand.DepotID=Stock.DepotID	AND CompanyID=''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' '
					
						IF @UserAccountID='00000000-0000-0000-0000-000000000000'	 or @ParameterAdmin&power(CONVERT(bigint,2),33)=power(CONVERT(bigint,2),33)		
							SET @SQL1+= '  WHERE CompanyBrand.DepotID IS NULL '
					
				
					END	 
					SET @SQL1+= ' GROUP BY Stock.ProductVariationID,Stock.ProductID  '

				
					SET @SQL1+= ' ) as tblStock on tblStock.ProductID=Product.ProductID '
					
			end
		/* Depoya Göre Sepete Ekleme */
		if CAST(isnull(@depotID,0) AS NVARCHAR)<>'0' and not CAST(@CompanyID AS NVARCHAR(50)) is null		
		SET @SQL1+= 'inner join stock with (nolock) on stock.productID=Product.ProductID and stock.depotID='+ CAST(isnull(@depotID,0) AS NVARCHAR)+' '

		SET @SQL1+= '
			 Left join (select sum(CartDetail.Quantity) as CartQuantity,ProductVariationID from CartDetail with (nolock) where 
			 customerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' 
			 '
  
  if ISNULL(CAST(@ProductVariationID AS NVARCHAR),'0')='0'
  SET @SQL1+= 'AND CartDetail.ProductID=' + CAST(@ProductID AS NVARCHAR)
  else
  SET @SQL1+= ' AND CartDetail.ProductVariationID=' + CAST(@ProductVariationID AS NVARCHAR)



			 /* Depoya Göre Sepete Ekleme */
			 if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
			 SET @SQL1+= ' and cartdetail.depotID='+ CAST(isnull(@DepotID,0) AS NVARCHAR)+' '
			 SET @SQL1+= '
			  group by CartDetail.ProductVariationID 
			
  ) as tbl on ProductVariation.ProductVariationID = tbl.ProductVariationID
  where  '
  
  if ISNULL(CAST(@ProductVariationID AS NVARCHAR),'0')='0'
  SET @SQL1+= ' ProductVariation.ProductID=' + CAST(@ProductID AS NVARCHAR)
  else
  SET @SQL1+= ' ProductVariation.ProductVariationID=' + CAST(@ProductVariationID AS NVARCHAR)

  
  if @HasStock='1' or @HasStock=4/* Stok Takibi yap. Stokta olmayan ürünlerde siparişe izin verme */
  BEGIN
  	/* Depo Gizleme */
	IF @ParameterAdmin&power(2,22)=  POWER(2,22)  /* depo gizle artlastik bazı firmlar bazı depoları görmüyor */
		SET @SQL1+= '  and ( Product.HasStock=0 or isnull(tblStock.StockNumber,0)-isnull(tblStock.StockNumberBuffer,0)-isnull(tbl.CartQuantity,0)>='+ CAST(@Quantity AS NVARCHAR) +') '
	/* Depoya Göre Sepet ekleme */
	else if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35) /* depo bazında sepete ekleme */
	begin
	/*  Ferit Ekledi  */
	if(not CAST(@CompanyID AS NVARCHAR(50)) is null and isnull(@DepotID,0)>0)
	begin
	set @SQL1+=' and product.ProductID=  (select ProductID from stock with (nolock) where ProductID='+CAST(@ProductID AS NVARCHAR)+' and depotID='+CAST(@DepotID AS NVARCHAR)+'
							 and (   StockNumber-isnull(StockNumberBuffer,0)>='+ CAST(@Quantity AS NVARCHAR) +'))'
	end
	/*  Ferit Ekledi  */
	else

	begin
	SET @SQL1+= ' and ( Product.HasStock=0  or isnull(stock.StockNumber,0)-isnull(stock.StockNumberBuffer,0)-isnull(tbl.CartQuantity,0)>='+ CAST(@Quantity AS NVARCHAR) +') '
	end
	end
		
   else
   begin

 
	if(@Trantype=6)
	begin
	SET @SQL1+= '  and
  ( Product.HasStock=0 or isnull(ProductVariation.StockNumber,0)-isnull(ProductVariation.StockNumberBuffer,0)>=
  
   /*Ferit ekledi daha düzgün bir yapı oldu. bana sorun*/
  CASE
    /* 1️ Sepet boş (ilk ekleme)*/
    WHEN ISNULL(tbl.CartQuantity, 0) = 0 THEN '+ CAST(@Quantity AS NVARCHAR) +'

    /* 2️ Sepet dolu + EKLEME*/
    else
         ISNULL(tbl.CartQuantity, 0) + '+ CAST(@Quantity AS NVARCHAR) +'
	end
   '
	end
	else
	begin
	 
	SET @SQL1+= ' 
	/* 3 Sepet dolu + GÜNCELLEME*/
	and
  ( Product.HasStock=0 or isnull(ProductVariation.StockNumber,0)-isnull(ProductVariation.StockNumberBuffer,0)>='+ CAST(@Quantity AS NVARCHAR) +'
   '
	end
	
     /* Ferid  sepetle ilgili bir durum olursa aşağıya bakınız. */
   if (ISNULL(@PriceID,0))<>0 
   begin 
   set @SQL1 += '*(select isnull(FixedPurchaseCount,1) from price (nolock)  where PriceID ='+ISNULL(CAST(@PriceID AS NVARCHAR),0)+'))'
   end
   else 
   begin
      set @SQL1 += ')'
   end
   end

  END
  if isnull(@MaximumOrderQuantity,0)>0
	set @SQL1+= '   and (cast(ISNULL(cast(tbl.CartQuantity as float), 0) + '+ CAST(@Quantity AS NVARCHAR) +' as int))<'+ CAST(@MaximumOrderQuantity AS NVARCHAR) +' '


  SET @SQL1+='
  If @MaxOrder is Null
					 Begin
				 		SELECT        Code as ErrorCode, Description AS Error
						FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
						WHERE        (Code = ''CartNoStock'') AND (LanguageCode = '''+@LanguageCode+''')
						return
					End
					'
					If @Trantype=6
					  SET @SQL1+='
	else if  @MaxOrder>0 and @MaxOrder<@CartQuantity+'+ CAST(@Quantity AS NVARCHAR) +'
					 Begin
				 		SELECT        Code as ErrorCode, Replace(Description,''@MaxOrder'', @MaxOrder) AS Error
						FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
						WHERE        (Code = ''MaxOrder'') AND (LanguageCode = '''+@LanguageCode+''')
						return
					End 
	 
					 '
					 else If @Trantype=8
					  SET @SQL1+='
	else if  @MaxOrder>0 and @MaxOrder<'+ CAST(@Quantity AS NVARCHAR) +'
					 Begin
				 		SELECT        Code as ErrorCode, Replace(Description,''@MaxOrder'', @MaxOrder) AS Error
						FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
						WHERE        (Code = ''MaxOrder'') AND (LanguageCode = '''+@LanguageCode+''')
						return
					End 
	 
					 '

					 if(@Trantype=6)
					 begin
					 if(@ParameterOrder&power(CONVERT(bigint,2),40)=power(CONVERT(bigint,2),40))
					begin
					
				      DECLARE @ErrCode NVARCHAR(50)

					  SET @SQL1+='
					if exists(
					
					select VariationField2 from CartDetail (nolock)
					inner join ProductVariation (nolock) on CartDetail.ProductVariationID=ProductVariation.ProductVariationID
					where CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
					and VariationField2<> (select VariationField2 from ProductVariation where 
					'
					IF isnull(@ProductVariationID,0) > 0
					BEGIN
						SET @SQL1+='
							ProductVariationID='+CAST(@ProductVariationID AS NVARCHAR)+'
						'
						SET @ErrCode='CartVariationGroup'
					END
					ELSE
					BEGIN
						SET @SQL1+='
							ProductID='+CAST(@ProductID AS NVARCHAR)+'
						'
						SET @ErrCode='CartGroup'
					END
					SET @SQL1+='
					)
					and VariationField2 is not null
					and isnull(CartDetail.CartType,0)=0
					group by VariationField2
					)
					begin
					SELECT        Code as ErrorCode, Description AS Error
						FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
						WHERE        (Code = '''+@ErrCode+''') AND (LanguageCode = '''+@LanguageCode+''')
						return
					end
	 
					 '
					end
					end

	

				 IF (@HasStock=3 )
					 begin
						/* Depoya Göre Sepet Ekleme */
						 if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35) and not CAST(@CompanyID AS NVARCHAR(50)) is null
							 begin
								SET @SQL1+='
							if not exists(select Stocknumber from stock with (nolock) where ProductID='+CAST(@ProductID AS NVARCHAR)+' and depotID='+CAST(@DepotID AS NVARCHAR)+'
							 and (   StockNumber-isnull(StockNumberBuffer,0)>='+ CAST(@Quantity AS NVARCHAR) +'))
							 '
							 end
						 else
							 begin
								SET @SQL1+='
							if not exists(select Stocknumber from ProductVariation with (nolock) where ProductID='+CAST(@ProductID AS NVARCHAR)+' 
							 and (   ProductVariation.StockNumber-isnull(ProductVariation.StockNumberBuffer,0)>='+ CAST(@Quantity AS NVARCHAR) +'))
							 '
							 end
					 SET @SQL1+='
					 Begin
				 		SELECT        Code as ErrorCode, Description AS Error
	FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
	WHERE        (Code = ''CartQuantityBiggerThenStock'') AND (LanguageCode = '''+@LanguageCode+''')
					 return
					 End
					 '
					 END
					 /* Eğer sepete daha önce ürün atıldıysa uyarı çıkartıyor */
				if (@ParameterOrder&power(CONVERT(bigint,2),28)=power(CONVERT(bigint,2),28) and @Trantype=6 and @HasStockChanged=0)
					BEGIN
				
					SET @SQL1+=' 
						if 	exists(SELECT  TOP 1 productID FROM CartDetail WHERE customerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' '
						
						if(isnull(@ProductVariationID,0)<>0) /* ferit ekledi. safir için variationid null geliyor */
						begin
						Set @SQL1+='		AND ProductVariationID='+CAST(@ProductVariationID AS NVARCHAR)+'	'
						end
						if(isnull(@ProductID,0)<>0) /* ferit ekledi. safir için variationid null geliyor */
						begin
						Set @SQL1+='		AND ProductID='+CAST(@ProductID AS NVARCHAR)+'	'
						end
						if not @DepotID is null
						Set @SQL1+='  and depotID='+CAST(@DepotID AS NVARCHAR)+' '
						

						set @SQL1+=')'
			
					 SET @SQL1+='
					 Begin
				 		SELECT        Code as ErrorCode, Description AS Error
						FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
						WHERE        (Code = ''CartAlreadyStock'') AND (LanguageCode = '''+@LanguageCode+''')
						return
					End
					 '


					END
/* saygili için yapıldı. Eğer sepette pesin ödemeli ürün varsa vadeli ürün atamıyor. yada tam tersi. */

if @Trantype!=8
begin


if @DBName='b2bsaygili'
begin
set @SQL1+='
if  exists (select top 1 PaymentType from CartDetail with (nolock) where CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''')
begin
	if '''+cast(@PaymentType as nvarchar(50))+'''<>'''+CAST(@FilterExpiry AS NVARCHAR(50))+'''
	begin
		if '''+CAST(@FilterExpiry AS NVARCHAR(50))+'''=''1''
			SELECT        Code as ErrorCode, Description AS Error
			FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
			WHERE        (Code = ''ExpiryPrice'') AND (LanguageCode = ''TR'')
		else
			SELECT        Code as ErrorCode, Description AS Error
			FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
			WHERE        (Code = ''CashPrice'') AND (LanguageCode = ''TR'')
		return
	end
end
'
end

/* ogretmenevde için yapıldı. Eğer Sepete Pesin ürün atıldıysa (ParameterProduct=0) pesin olmayan ürün atılmasına izin vermiyor. Uyarı çıkıyor */
if @DBName='b2bogretmenevde'
begin
set @SQL1+=' 
Declare @CartDetailCartType int
set @CartDetailCartType = (select top 1 ParameterProduct from Cartdetail with (nolock) where CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''')
	if @CartDetailCartType <>'''+CAST(@ParameterProduct AS NVARCHAR(50))+'''
	begin
		if '''+CAST(@ParameterProduct AS NVARCHAR(50))+'''=''0''
			SELECT        Code as ErrorCode, Description AS Error
			FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
			WHERE        (Code = ''CashPrice'') AND (LanguageCode = ''TR'')
		else 
			SELECT        Code as ErrorCode, Description AS Error
			FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
			WHERE        (Code = ''ExpiryPrice'') AND (LanguageCode = ''TR'')
		return
	end
'
end
end
	if isnull(@VariationValueID,'')<>''
	Begin
	Set  @Counter= len(@VariationValueID) - len(replace(@VariationValueID, ',', ''))



if @Counter=0
set @value1=@VariationValueID
else
set @value1 =(SELECT SUBSTRING(@VariationValueID, 0,  CHARINDEX(',',@VariationValueID ) ))


if not @value1 is null
set @SqlString+=' and ProductVariation.VariationValueID1=' + @value1


if @Counter>=1
Begin
set @Value2=(SELECT SUBSTRING(replace(@VariationValueID,@value1+',',''), 0,1000))
if (CHARINDEX(',',@Value2 ))<>''
set @value2 =(SELECT SUBSTRING(@Value2, 0,  CHARINDEX(',',@Value2 ) ))
set @SqlString+=' and ProductVariation.VariationValueID2=' + @value2
End

if @Counter>=2
Begin

set @value3 =(SELECT SUBSTRING(replace(@VariationValueID,@value1+','+@value2+',',''), 0,1000))
if (CHARINDEX(',',@Value3 ))<>''
set @value3 =(SELECT SUBSTRING(@Value3, 0,  CHARINDEX(',',@Value3 ) ))


set @SqlString+=' and ProductVariation.VariationValueID3=' + @value3
End

if @Counter>=3
Begin
set @value4 =(SELECT SUBSTRING(replace(@VariationValueID,@value1+','+@value2+','+@value3+',',''), 0,1000))

if (CHARINDEX(',',@Value4 ))<>''
set @value4 =(SELECT SUBSTRING(@Value4, 0,  CHARINDEX(',',@Value4 ) ))



set @SqlString+=' and ProductVariation.VariationValueID4=' + @value4
End



set @strCounter=cast(@Counter+2 as nvarchar(500));


End	

if isnull(@ProductVariationID,0)=0
BegIN
	SELECT @SQL1 += 'SELECT top 1 @ProductVariationID=ProductVariationID  from       ProductVariation  with (nolock)
						WHERE (ProductVariation.Active = 1) AND ProductVariation.ProductID='+CAST(@ProductID AS NVARCHAR)+' 
						'
						SELECT @SQL1 +=@SqlString
END			

/* Trantype=26 */

set @sql5 ='
declare @PriceID int
SET @PriceID='+ISNULL(CAST(@PriceID AS NVARCHAR),0)+'

'
/* Çağrı PriceID geldiği için Adet miktarını kontrol etmeden sepete ekleme yapıyordu. MaxQuantitiy verisine göre PriceID null yapılıyor. Böylece adet miktarı kontrolü yapılabiliyor. */
if @MaxQuantity>1
Set @PriceID=NULL
if isnull(@PriceID,0)=0
BEGIN
/* adet miktarına göre PriceID yi buluyor. */
select @SQL5 +='
declare @minquantity float=0
declare @maxquantity float=0
SELECT top 1 @PriceID=Price.PriceID FROM price with (nolock) WHERE productID = '+CAST(@ProductID AS NVARCHAR(100))+' AND
(price.customergroupID='+CAST(@CustomergroupID AS NVARCHAR(100))+' 

'

if not nullif(@CompanyID,0) is null /* Ferit ekledi eger sorun olursa, bestkalecivata için kontrol ekleyin (CompanyId bazlı fiyat gösterimi kullanan firmalar için yapıldı) */
				SELECT @SQL5+= ' and (ISNULL(Price.CompanyID,0)=0 or Price.CompanyID ='+CAST(@CompanyID as NVARCHAR(200)) + ')'


select @Sql5+=' ) and iif(isnull(price.minquantity,0)=0,0,price.minquantity) <='+CAST(@Quantity AS NVARCHAR(100))+' and iif(isnull(price.maxquantity,0)=0,1000000000,price.maxquantity)>='+CAST(@Quantity AS NVARCHAR(100))+'
/*and isnull(Price.CompanyID,0)=isnull((select top 1 CompanyID from Price with (nolock) where PriceID in (select PriceID from CartDetail with (nolock) where CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' 
and ProductID='+CAST(@ProductID AS NVARCHAR(100))+')),0)
ferit kaldirdi, bir hata çıkarsa incelenecek */
'


select @SQL5 +='
if  isnull(@PriceID,0)=0
Begin

SELECT top 1 @PriceID=Price.PriceID FROM price with (nolock) WHERE productID = '+CAST(@ProductID AS NVARCHAR(100))+' AND
price.customergroupID=(Select CustomerGroupID from Customergroup where isdefault=1)
if  isnull(@PriceID,0)=0 /* ikinci if i ferit ekledi. detaylı incelenecek */
Begin



 (SELECT      Code as ErrorCode, Replace(replace(Description,''@minquantity'',isnull(@minquantity,0)),''@maxquantity'',isnull(@maxquantity,0))+(select top 1 '' Minimum sipariş miktarı :''+ cast(MinQuantity as nvarchar(100)) from price where productID = '+CAST(@ProductID AS NVARCHAR(100))+' AND (price.customergroupID='+CAST(@CustomergroupID AS NVARCHAR(100))+' ))  AS Error
FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
WHERE        (Code = ''CartMinMax'') AND (LanguageCode = '''+@LanguageCode+'''))


Return
End
end


'
END
else
begin
select @SQL5 +='
declare @minquantity float=0
declare @maxquantity float=0
if not exists (SELECT top 1 Price.PriceID FROM price with (nolock) WHERE PriceID = '+CAST(@PriceID AS NVARCHAR(100))+' '


select @Sql5+=' and iif(isnull(price.minquantity,0)=0,0,price.minquantity) <='+CAST(@Quantity AS NVARCHAR(100))+' and iif(isnull(price.maxquantity,0)=0,1000000000,price.maxquantity)>='+CAST(@Quantity AS NVARCHAR(100))+')


Begin

 (SELECT      Code as ErrorCode, Replace(replace(Description,''@minquantity'',isnull(@minquantity,0)),''@maxquantity'',isnull(@maxquantity,0))+(select top 1 '' Minimum sipariş miktarı :''+ cast(MinQuantity as nvarchar(100)) from price where productID = '+CAST(@ProductID AS NVARCHAR(100))+' AND (price.PriceID='+CAST(@PriceID AS NVARCHAR(100))+' ))  AS Error
FROM            _TestShopproMain.dbo.BankGlobalMessages with (nolock)
WHERE        (Code = ''CartMinMax'') AND (LanguageCode = '''+@LanguageCode+'''))


Return
End


'

end

	set @SpecialDiscount4=iif(CAST(@SpecialDiscount4 AS float)>100,'100',CAST(@SpecialDiscount4 AS NVARCHAR))
	set @SpecialDiscount5=iif(CAST(@SpecialDiscount5 AS float)>100,'100',CAST(@SpecialDiscount5 AS NVARCHAR))
		SET @SQL22='
			
		declare @CartRowCount int=0
		
		
		
		/* sincanlı sepetteki ürünleri silinmiş dedi diye kapattım şimdilik
		if ('+ CAST(@Quantity AS NVARCHAR) +'  = 0)
		Begin
			
			delete from CartDetail 
			WHERE CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
			AND CartDetail.ProductID='+CAST(@ProductID AS NVARCHAR)+' AND CartDetail.ProductVariationID=@ProductVariationID
		
			select 0
			return
		End*/

		delete from CartDetail where CartTime=1 and ExpiryDate<=GETDATE() 
		
		DELETE FROM	CartDetail where ParrentProductVariationID=@ProductVariationID and isnull(PromotionID,0)<>0 and IsItCartPromotion = 1 and CustomerID='''+ CAST(@CustomerID AS NVARCHAR(MAx))+''''	

		/* if CAST(isnull(@PromotionID,0) AS NVARCHAR)<>0 */
		/* SET @SQL22+=' Update CartDetail set  PromotionID= '+CAST(isnull(@PromotionID,0) AS NVARCHAR)+' WHERE CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and isnull(PromotionID,0)=0	AND ProductID='+CAST(@ProductID AS NVARCHAR) */
		
			IF @Trantype=8
			BEGIN
			SET @SQL22+='

			DECLARE @PackageQuantity decimal(18,2)
			DECLARE @ErrorType int=0

		select @PackageQuantity=iif(Product.HasStock=0,1,iif(isnull(Product.PackageQuantity,1)=0,1,Product.PackageQuantity)) FROM         CartDetail with (nolock) INNER JOIN
		ProductVariation with (nolock) ON CartDetail.ProductVariationID = ProductVariation.ProductVariationID INNER JOIN
		Product with (nolock) ON Product.ProductID = ProductVariation.ProductID
		WHERE     CartDetail.ID = '+ CAST(@CartID AS NVARCHAR) +'

		
		if (('+ CAST(@Quantity AS NVARCHAR) +'  % @PackageQuantity >0.0)and @PackageQuantity <>1.0)
		Begin
			set @ErrorType=1
		End
		else
		Begin
			DECLARE @RowsChanged INT
			UPDATE CartDetail
			SET Quantity='+ CAST(@Quantity AS NVARCHAR) +',
			ProductNote = ISNULL(@p_ProductNote, N''''),
			PriceID=@PriceID '
			IF isnull(@DiscountedPrice,0) > 0 and @UserAccountID <> '00000000-0000-0000-0000-000000000000' /* temsilci ise */
			BEGIN
				IF @ParameterOrder&65536=65536 /* sepette fiyatlar kdv dahil ise */
					SET @SQL22 += ' ,PriceValue = ' + CAST(@DiscountedPrice AS NVARCHAR(20)) + ' / (1 + Product.TaxRatio / 100.0) '
				ELSE
					SET @SQL22 += ' ,PriceValue = ' + CAST(@DiscountedPrice AS NVARCHAR(20)) + ' '
				IF (@DBName = 'work1' or @DBName = 'b2bolusum')
					SET @SQL22 += ' / CASE WHEN pr.CurrencyID <> ' + CAST(@CompanyCurrencyID AS NVARCHAR(2)) + ' THEN NULLIF(c.SalePrice, 0) ELSE 1 END '
			END
			SET @SQL22+= ' FROM CartDetail with (nolock) INNER JOIN
			ProductVariation with (nolock) ON CartDetail.ProductVariationID = ProductVariation.ProductVariationID INNER JOIN
			Product with (nolock) ON Product.ProductID = ProductVariation.ProductID '

			/* cari ile ürün currency'leri farklı olduğunda sepetten girilen özel fiyatı kur değerine böler. ismail.11626 */
			IF (@DBName = 'work1' or @DBName = 'b2bolusum') and isnull(@DiscountedPrice,0) > 0 and @UserAccountID <> '00000000-0000-0000-0000-000000000000' /* temsilci ise */
				SET @SQL22+= '
					LEFT JOIN Price pr WITH (NOLOCK) ON pr.PriceID = @PriceID
					LEFT JOIN Currency c WITH (NOLOCK)	ON c.CurrencyID = pr.CurrencyID
				'

			/* Depot Gizleme */
			IF @ParameterAdmin&power(2,22)=  POWER(2,22) 
			begin
				SET @SQL22+= 'INNER JOIN (select Stock.ProductID, '
				
		
					SET @SQL22+= 'sum(isnull(StockNumber,0)) as StockNumber,sum(isnull(StockNumberBuffer,0)) as StockNumberBuffer,Stock.ProductVariationID  '
		
				
				SET @SQL22+= 'from Stock with (nolock)
							 inner join Depot with (nolock) on stock.depotID=Depot.DepotID and Depot.Active=1 and isnull(Depot.ParameterDepot,0)&2!=2'
				/* Depot Gizleme */
				IF @ParameterAdmin&power(2,22)=  POWER(2,22) 
					BEGIN
						SET @SQL22+= 'LEFT JOIN CompanyBrand with (nolock) ON CompanyBrand.DepotID=Stock.DepotID	AND CompanyID=''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' '
					
						IF @UserAccountID='00000000-0000-0000-0000-000000000000' or @ParameterAdmin&power(CONVERT(bigint,2),33)=power(CONVERT(bigint,2),33)		
							SET @SQL22+= '  WHERE CompanyBrand.DepotID IS NULL '
					
						SET @SQL22+= ' GROUP BY Stock.ProductVariationID,Stock.ProductID,StockNumber,StockNumberBuffer '
					END	 

					SET @SQL22+= ' ) as tblStock on tblStock.ProductVariationID=ProductVariation.ProductVariationID '
			
					
			end
			SET @SQL22+='
			WHERE     CartDetail.ID = '+ CAST(@CartID AS NVARCHAR) +'  '
			
		
				
			  	if CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)<>0 /* presales te penti için ürünler */
				SET @SQL22+=' and CartDetail.CustomerAddressID='+CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)

			SET @SQL22+='
			set @RowsChanged = (SELECT @@rowcount AS ''RowsChanged'')

			if  (@RowsChanged<>0)
				SELECT 0 as ErrorCode,Null As Error
			else
				SELECT 999 as ErrorCode,''Check'' As Error
	END
			'
				

			
			END
		else IF @Trantype=6
		Begin
		




		SET @SQL22+=
		/* Burasını mal fazlası ve lesnevi promosiyon için kontol ekledim CAST(isnull(@PromotionID,0) AS NVARCHAR) */
		 'IF (' +  CAST(isnull(@PromotionTypeID,0) AS NVARCHAR) +' <>3  or ' +  CAST(isnull(@PromotionID,0) AS NVARCHAR) +' <>0)  and EXISTS(SELECT top 1 ID FROM CartDetail with (nolock) '
		 if(CAST(@DiscountID AS NVARCHAR)<>0)
		 begin 
		 	SET @SQL22+=
		 ' left join Discount with (nolock) on Discount.DiscountID=CartDetail.DiscountID '
		 end
 			 	SET @SQL22+=' WHERE  ' +  CAST(isnull(@PromotionID,0) AS NVARCHAR) +' = isnull(CartDetail.PromotionID,0) and PriceID=@PriceID and CustomerID='''+ CAST(@CustomerID AS NVARCHAR(50))+''' AND ProductID='+ CAST(@ProductID AS NVARCHAR)+' and isnull(parrentProductVariationID,0)=0 AND ProductVariationID=@ProductVariationID and isnull(CartDetail.SpecialDiscount4,0)='+ CAST(isnull(@SpecialDiscount4,0) AS NVARCHAR)+' 	and isnull(CartDetail.SpecialDiscount5,0)='+ CAST(isnull(@SpecialDiscount5,0) AS NVARCHAR)+' 
		  '
		  	if CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)<>0 /* presales te penti için ürünler */
				SET @SQL22+=' and CartDetail.CustomerAddressID='+CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)

		  if(CAST(@DiscountID AS NVARCHAR)<>0)
		 begin 
		 	SET @SQL22+=  ' and Discount.DiscountID='+CAST(@DiscountID AS NVARCHAR)+'' 
			end
		 	SET @SQL22+=' AND CampaignID='+ CAST(@CampaignID AS NVARCHAR)+' AND CartID='+cast(@CartID as nvarchar)+''
			/* Depoya göre sepete ekleme */
			if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
			SET @SQL22+='  and DepotID='+cast(@DepotID as nvarchar)+'  '
	
	/*
	teklif ve sepete ayrı ayrı ürün girilemediği için aşağıdaki filtre eklendi
	*/
			SET @SQL22+='  and isnull(Carttype,0) = isnull('+cast(@CartType as nvarchar)+' , 0) '

SET @SQL22+=')
		BEGIN

			UPDATE CartDetail 
			'
			 if CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)<>0 and @Barcode is null /* presales te penti için ürünler */
			SET @SQL22+='SET CartDetail.Quantity='+CAST(@Quantity AS NVARCHAR)+','
			else
			SET @SQL22+='SET CartDetail.Quantity=CartDetail.Quantity+'+CAST(@Quantity AS NVARCHAR)+','

			SET @SQL22+= '
			
			CartDetail.SpecialDiscount4 =isnull('+ CAST(@SpecialDiscount4 AS NVARCHAR)+',CartDetail.SpecialDiscount4 ),
			CartDetail.SpecialDiscount5 =isnull('+ CAST(@SpecialDiscount5 AS NVARCHAR)+',CartDetail.SpecialDiscount5 ),
			'

			IF (@ProductNote<>'' AND @ProductNote IS NOT NULL)
			BEGIN
				/* [SQLi] ProductNote parametre olarak eklenir */
				SET @SQL22+= '
					CartDetail.ProductNote = CartDetail.ProductNote + N'' / '' + @p_ProductNote,
				'
			END

     		SET @SQL22+= '
			PriceID= @PriceID,
			IsItCartPromotion= ' + cast(@IsItCartPromotion as nvarchar(max)) + '
			from 	ProductVariation with (nolock) inner join 	CartDetail with (nolock) on  ProductVariation.ProductVariationID=CartDetail.ProductVariationID
			INNER JOIN  Product with (nolock) ON Product.ProductID = ProductVariation.ProductID
			 Left join (select sum(CartDetail.Quantity) as CartQuantity,ProductVariationID from CartDetail with (nolock) where CartDetail.CartTime=1 and CartDetail.ExpiryDate>GETDATE()  AND CartDetail.ProductVariationID=@ProductVariationID
			 group by CartDetail.ProductVariationID 
  ) as tbl on ProductVariation.ProductVariationID = tbl.ProductVariationID
  
			WHERE CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
			AND CartDetail.ProductID='+CAST(@ProductID AS NVARCHAR)+' AND CartDetail.ProductVariationID=@ProductVariationID
				'
			  	if CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)<>0 /* presales te penti için ürünler */
				SET @SQL22+=' and CartDetail.CustomerAddressID='+CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)
			/* Depoya göre sepete ekleme */
			if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
			SET @SQL22+='  and CartDetail.DepotID='+cast(@DepotID as nvarchar)+'  '

			SET @SQL22+='
				set @CartRowCount=@@rowcount
				
			'

		SET @SQL22+=
		'END
		ELSE
		BEGIN '

		
	
	/* IF @TaxInRatio = 1 and @LanguageCode='TR' and @DiscountedPrice>0 */
	/* set @DiscountedPrice = @DiscountedPrice/1.18 */

		DECLARE @retval float   
	DECLARE @ParmDefinition nvarchar(500);
	
		SET @SQL22+= '
			declare @Price decimal(18,6)
			declare @TaxRatio decimal(18,6)		 
			select @TaxRatio=TaxRatio from Product with (nolock) where ProductID='+ CAST(@ProductID AS NVARCHAR) +'
		'
		IF (@DBName = 'work1' or @DBName = 'b2bolusum') and isnull(@DiscountedPrice,0) > 0 and @UserAccountID <> '00000000-0000-0000-0000-000000000000'
		SET @SQL22+= '	
			declare @CurrencySalePrice decimal(18,6)	
			SELECT @CurrencySalePrice=c.SalePrice FROM Price pr WITH (NOLOCK)
			INNER JOIN Currency c WITH (NOLOCK)	ON c.CurrencyID = pr.CurrencyID	
			WHERE pr.PriceID = @PriceID
		'

		IF isnull(@DiscountedPrice,0) > 0 and @UserAccountID <> '00000000-0000-0000-0000-000000000000' /* temsilci ise */
		BEGIN
			IF @ParameterOrder&65536=65536  /* sepette fiyatlar kdv dahil ise */
				SET @SQL22 += 'set @Price = ' + CAST(@DiscountedPrice AS NVARCHAR(20)) + ' / (1 + @TaxRatio / 100) '
			ELSE
				SET @SQL22 += 'set @Price = ' + CAST(@DiscountedPrice AS NVARCHAR(20)) + ' '

			IF (@DBName = 'work1' or @DBName = 'b2bolusum')
				SET @SQL22 += ' / CASE WHEN @PriceID <> ' + CAST(@CompanyCurrencyID AS NVARCHAR(2)) + ' THEN NULLIF(@CurrencySalePrice, 0) ELSE 1 END '
		END

		SET @SQL22+= ' INSERT INTO CartDetail(CustomerAddressID,CustomerID, ProductID, ProductVariationID,VariationID, Quantity, PriceValue,SpecialDiscount4, SpecialDiscount5, CampaignID,ExpiryDate, CartTime,PromotionID, IsItCartPromotion, ParrentProductVariationID,PriceID,DiscountID,ProductOptionIDS,CartID,IsBook,ProductNote,CartType,UserAccountID,CompanyID,PaymentType,DepotID,ParameterProduct)
			VALUES('+ CAST(@CustomerAddressID AS NVARCHAR)+' ,'''+ CAST(@CustomerID AS NVARCHAR(50)) +''','+ CAST(@ProductID AS NVARCHAR) +',@ProductVariationID,'+ CAST(@VariationID AS NVARCHAR) +','+ CAST(@Quantity AS NVARCHAR) +',@Price,'+ CAST(@SpecialDiscount4 AS NVARCHAR) +','+ CAST(@SpecialDiscount5 AS NVARCHAR)+' ,'+ CAST(@CampaignID AS NVARCHAR) +',DATEADD(MINUTE,'+ CAST(@CartTimeValue AS NVARCHAR) +',GETDATE()),'+ CAST(isnull(@CartTime,0) AS NVARCHAR) +','+ CAST(isnull(@PromotionID,0) AS NVARCHAR) +', ' + cast(@IsItCartPromotion as nvarchar(max)) + ', ' + cast(@ParrentProductVariationID as nvarchar(max)) + ' , @PriceID , ' + cast(@DiscountID as nvarchar(max)) + ', @p_ProductOptionIDS ,'+CAST(@CartID AS NVARCHAR)+','+cast(@IsBook as nvarchar)+', ISNULL(@p_ProductNote, N'''') ,'+cast(isnull(@CartType,0) as nvarchar)+','''+ CAST(@UserAccountID AS NVARCHAR(50)) +''','+ CAST(isnull(@CompanyID,0) AS NVARCHAR) +',iif('+ CAST(isnull(@ParameterProduct,0) AS NVARCHAR) +'=1,'+ CAST(isnull(@ParameterProduct,0) AS NVARCHAR) +','+ CAST(isnull(@FilterExpiry,0) AS NVARCHAR) +'),'+ isnull(CAST(@DepotID AS NVARCHAR),'NULL') +','+isnull(CAST(@ParameterProduct AS NVARCHAR),0) +')

			/*MASPAR Cartdetail e UserAccountID ve CompanyID verisi eklendi.*/

			set @CartRowCount=@@rowcount
		END	
			SELECT 0 as ErrorCode,Null As Error	
		
		
		
		 '
		End
	SET @SQL22+='
		
	
		
		declare @PromotionValue float
		declare @PromotionTypeID int
		declare @PromotionID int
		declare @MinQuantityToBeTaken float
		CREATE TABLE #TempCategoryIDs
		(    ID int
		)
		DECLARE @Names VARCHAR(8000)
						SELECT  @Names = COALESCE(@Names + '', '', '''') +  tbl.CategoryPath FROM 
		(select Category.CategoryPath from Category with (nolock) where CategoryID in (select CategoryID from ProductCategory with (nolock) where ProductCategory.ProductID='+ CAST(@ProductID AS NVARCHAR) +'))  as tbl;
		INSERT INTO #TempCategoryIDs                  
		SELECT DISTINCT CAST(value AS int) FROM STRING_SPLIT(@Names, '','') WHERE CAST(value AS int) <> 0
		SELECT   distinct top 1  @PromotionID= Promotions.PromotionID, @MinQuantityToBeTaken=MinQuantityToBeTaken,      @PromotionValue=Promotions.PromotionValue ,@PromotionTypeID=PromotionTypeID   

		FROM         Promotions with (nolock) LEFT OUTER JOIN
						PromotionalGiftIDs with (nolock) ON PromotionalGiftIDs.PromotionID = Promotions.PromotionID LEFT JOIN
						Product with (nolock) ON Product.ProductID = PromotionalGiftIDs.PromotionalGiftIDs
						LEFT JOIN ProductVariation with (nolock) ON ProductVariation.ProductID=Product.ProductID AND ProductVariation.VariationID=0
						LEFT JOIN Price with (nolock) ON Price.ProductVariationID=ProductVariation.ProductVariationID
		where ((( Promotions.PromotionID in (  select Promotions.PromotionID from Promotions with (nolock) where brandID=(select top 1 BrandID from Product with (nolock) where Product.ProductID='+ CAST(@ProductID AS NVARCHAR) +')   )
		) or Promotions.CategoryID in (   select * from #TempCategoryIDs) or ( Promotions.PromotionID in (  select PromotionalProductIDs.PromotionID from PromotionalProductIDs with (nolock) where PromotionalProductIDs='+ CAST(@ProductID AS NVARCHAR) +')))
								and                 Promotions.PromotionCategoryID<>0 and  (Promotions.Active = 1) AND (Promotions.Deleted = 0)  AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.3002'')  and  not Promotions.PromotionID in (              (SELECT    Promotions.PromotionID  FROM     PromotionalProductIDs with (nolock)                                            INNER JOIN Promotions with (nolock) ON PromotionalProductIDs.PromotionID = Promotions.PromotionID                          WHERE   (Promotions.Active = 1) AND (Promotions.Deleted = 0)  AND GETDATE() BETWEEN ISNULL( Promotions.StartDate, ''01.01.2000'') AND ISNULL(Promotions.EndDate, ''01.01.3002'')   and   (PromotionalProductIDs.PromotionalProductIDs =  '+ CAST(@ProductID AS NVARCHAR) +') and ForcedGetAll=1))) and Promotions.MinQuantityToBeTaken<=(select sum(Quantity) FROM	CartDetail where productID='+ CAST(@ProductID AS NVARCHAR) +' and isnull(PromotionID,0)=0 and IsItCartPromotion <> 1 and CustomerID='''+ CAST(@CustomerID AS NVARCHAR(MAx))+''')	
		order by MinQuantityToBeTaken desc
		drop TABLE #TempCategoryIDs       

			if (isnull(@PromotionValue,0)>0 and @PromotionTypeID=3)
					Begin 
	



					
					INSERT INTO CartDetail(CustomerID, ProductID, ProductVariationID,  Quantity, SpecialDiscount4, PromotionID, IsItCartPromotion, PriceID, ParrentProductVariationID,ExpiryDate, CartTime,UserAccountID,CompanyID,PaymentType,DepotID,ParameterProduct)
			VALUES('''+ CAST(@CustomerID AS NVARCHAR(50)) +''','+ CAST(@ProductID AS NVARCHAR) +',@ProductVariationID,CAST('+CAST(@Quantity AS NVARCHAR(100))+'/@MinQuantityToBeTaken as INT)* @PromotionValue,100,@PromotionID, 1, @PriceID,@ProductVariationID,DATEADD(MINUTE,'+ CAST(@CartTimeValue AS NVARCHAR) +',GETDATE()),'+ CAST(isnull(@CartTime,0) AS NVARCHAR)+','''+ CAST(@UserAccountID AS NVARCHAR(50)) +''','+ CAST(isnull(@CompanyID,0) AS NVARCHAR) +',iif('+ CAST(isnull(@ParameterProduct,0) AS NVARCHAR) +'=1,'+ CAST(isnull(@ParameterProduct,0) AS NVARCHAR) +','+ CAST(isnull(@FilterExpiry,0) AS NVARCHAR) +'),'+ isnull(CAST(@DepotID AS NVARCHAR),'NULL') +','+isnull(CAST(@ParameterProduct AS NVARCHAR),'NULL') +')
					End
		/*MASPAR Cartdetail e UserAccountID ve CompanyID verisi eklendi.*/
		'
	/* print @SQL22 */








	/* [SQLi] exec() yerine sp_executesql: serbest metin alanları parametre olarak gönderilir */
	DECLARE @SQLCartFull NVARCHAR(MAX) = @SQL1 + @SQL5 + @SQL22
	DECLARE @p_ProductNoteVal NVARCHAR(250) = CAST(ISNULL(@ProductNote, '') AS NVARCHAR(250))
	DECLARE @p_ProductOptionIDSVal NVARCHAR(50) = CAST(ISNULL(@ProductOptionIDS, '') AS NVARCHAR(50))

	EXEC sp_executesql @SQLCartFull,
		N'@p_ProductNote NVARCHAR(250), @p_ProductOptionIDS NVARCHAR(50)',
		@p_ProductNote = @p_ProductNoteVal,
		@p_ProductOptionIDS = @p_ProductOptionIDSVal

	/* select @sqltest */
	/* select @SQL1 */
	/* select @SQL5 */
	/* select @SQL22 */
	/* select 	(@SQL1+@SQL5+@SQL22) */
	/* select @SQL22 */
	/* END */
END /* InsertCart */

/* Kullanılıyor */

/* TRANTYPE 9: Müşterinin sepet(ler)ini siler. @CartID virgüllü ID listesi olabilir.
   Boşsa CartType'a göre aktif satırların hepsi silinir. Sonuç seti yok. */
IF @Trantype=9 /* Customer'a Ait cartı temizliyoruz */
BEGIN
	/* [SQLi] @CartID yukarıda yalnızca rakam/virgül içerecek şekilde doğrulandı */
	SET @SQL1='
		USE ' + QUOTENAME(@DBName) + '
	Delete From  Cart  WHERE
	 CustomerID='''+CAST(@CustomerID AS NVARCHAR(100))+''' '
	 
	 	 if @CartID<>''
	 SET @SQL1+='
	 AND ID in ('+
    REVERSE(
        STUFF(
            REVERSE(LTRIM(RTRIM(@CartID))), 
            1, 
            CASE WHEN SUBSTRING((REVERSE(LTRIM(RTRIM(@CartID)))), 1, 1) = ',' THEN 1 ELSE 0 END, 
            ''
        )
    )+') '

	SET @SQL1+='
	Delete From  CartDetail 
	 WHERE CustomerID='''+CAST(@CustomerID AS NVARCHAR(100))+'''
	   and isnull(cartdetail.CartType,0)= '''+cast( isnull(@CartType,0) as nvarchar(100))+''' '
	 
	 if @CartID<>''
		SET @SQL1+='AND ID in ('+REVERSE(
			STUFF(
				REVERSE(LTRIM(RTRIM(@CartID))), 
				1, 
				CASE WHEN SUBSTRING((REVERSE(LTRIM(RTRIM(@CartID)))), 1, 1) = ',' THEN 1 ELSE 0 END, 
				''
			)
		)+') '
	 else
		SET @SQL1+='AND isnull(Active,1) = ''1'' ' /* sepetten Active 1 olan ürünleri siler. ismail */

	EXEC SP_EXECUTESQL @SQL1
	/* select @SQL1 */
END


/* TRANTYPE 141: Sepet rozet sayısı. ParameterOrder 2^33 açıksa satır sayısı, değilse adet toplamı.
   Dönen sütun: TotalCartCount. */
if @Trantype=141 /* Sepet adet toplamı */
BEGIN
	set @SQLURUN=' use '+QUOTENAME(@DBNAME)+' select '	
	if @ParameterOrder&'8589934592' > '0'
		set @SQLURUN+='count(*)  '
		else
		begin

	
	begin
		set @SQLURUN+='isnull(sum(Quantity),0) '
	 end
	 end
		
	set @SQLURUN+='as TotalCartCount from Cartdetail (nolock)
	inner join product (nolock) on Product.ProductID=CartDetail.ProductID and isnull(Product.Active,1)=1
	where Cartdetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''' and isnull(CartType,0)=isnull('''+cast(@CartType as nvarchar)+''' , 0) and (Cartdetail.active = 1 or Cartdetail.active is null)
	 AND CartID = '''+CAST(ISNULL(@CartID,0) AS NVARCHAR)+'''
	'
		

/* if(@ParameterOrder&power(CONVERT(bigint,2),39)=power(CONVERT(bigint,2),39)) */
/* begin */
/* set @SQLURUN+='  group by */
/* PackageQuantity  ' */
/* end */

	EXEC SP_EXECUTESQL @SQLURUN
	/* select @SQLURUN */
END



/* TRANTYPE 24: Sepet sayfası listesi. Fiyat, 1-14 iskontolar, özel ve promosyon indirimleri,
   stok, depo, kategori grubu, sayfalama. Ek tablolar: kategori özeti (2^13) veya boş tablo, ve kur listesi
   (yalnız b2bemooptik) veya boş tablo. Promosyon limiti aşılmışsa promosyonu pasif yapar (yan etki).
   TRANTYPE 14: Sepet toplamı. CartTotal, ShippingTotal, Pos para birimi bilgisi.
   POS vade oranı ve kargo hesabı dahil. @24To14=1 ise iç çağrı olarak CartTotalTemp günceller.
   TRANTYPE 240: Sepet özet bilgisi: GeneralTotal, adetler, ara toplam, KDV, ağırlık, hacim, palet
   ve kargo toplamı. Palet promosyonu varsa CartDetail.PromotionDiscount günceller (yan etki).
   Not: @SearchText parametreye NVARCHAR(150) olarak gönderilir, daha uzun arama metni kırpılır. */
IF @Trantype=24 or @Trantype=14 or @Trantype=240
BEGIN

/*boş ise cari ödeme tipi set edildi.*/

DECLARE @RetailCurrencyID int
set @RetailCurrencyID=@CurrencyID



if @PaymentMethodID is null
set @PaymentMethodID=3

			/* MASPAR Temsilci girişi yapıldığında CustomerID gelmeyecek. @CartAdmin=1 yaparak CompanyID ye göre sepeti gösterme yapılıyor. */
			if @CustomerID is null
				/* Tüm Sepetleri Görür */
				set @ParameterCustomer=POWER(2,8)


			SELECT @SQLURUN =''; 
			SET @CouponRatio =isnull(@CouponRatio,0)
IF @ParameterCompany & POWER(2, 12) = POWER(2, 12)
BEGIN
	/* [SQLi] Dinamik SQL yerine doğrudan, parametreli çağrı */
	EXEC _ShopProMain.._FrontProcPromotion @dbname = @DBName, @CustomerID = @CustomerID

	SELECT @SQLURUN = '';
END

/*
provacart burada setleniyor
*/
begin

	/* Çağrı isnull(ProductVariation.Stocknumber-ProductVariation.StocknumberBuffer,0) as  Stocknumber, (isnull(ProductVariation.Stocknumber,0)-isnull(ProductVariation.StocknumberBuffer,0) as  Stocknumber, olarak değiştirildi */
			SELECT @provacart += 
		'
				  from (SELECT
				Product.ProductID,
				0 AS CartDiscount,
				case when isnull(CartDetail.PromotionTypeID_,0) = 2 then CartDetail.PriceValue else Price.Price end as  ActualPrice,
				CartDetail.Quantity,
				cast(iIF(ISNULL(Price.FixedPurchaseCount, 1) > 1, Price.FixedPurchaseCount, iIF( ISNULL(Product.FixedPurchaseCount, 1) = 0, 1, ISNULL(Product.FixedPurchaseCount, 1))) as decimal (18,6)) AS FixedPurchaseCount,
				   iIF(@NoTax=1,0,isnull(product.taxratio,0)) as TaxRatio,
				   '
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @provacart +='0 AS Price,'
			END
			ELSE
			BEGIN
			/* SELECT @provacart +=' */
			/* CAST(IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue  *iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(cast(Currency.saleprice as decimal(18,6)),0) /@Saleprice), ' */

			/* SELECT @provacart +=' */
			/* iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(cast(Currency.saleprice as decimal(18,6)),0) /@Saleprice) * ' */

			/* sepet ürünlerini kendi kurlarıyla göster. */
			IF ((@ParameterOrder & POWER(CAST(2 AS bigint), 56)) = POWER(CAST(2 AS bigint), 56) AND @Trantype = 24)			
				SELECT @provacart += '
					CAST(IIF(ISNULL(CartDetail.PriceValue,0)>0,CartDetail.PriceValue,
				'
			else
				SELECT @provacart +='
					CAST(IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue  *iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(cast(Currency.saleprice as decimal(18,6)),0) /@Saleprice), 
					iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(cast(Currency.saleprice as decimal(18,6)),0) /@Saleprice) * 
				'

			SELECT @provacart +=' 
			iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'

	
				If @ParameterCompany&1=1 
				Select @provacart+= ' and 1<>1 '
				else
				if  @ParameterAdmin&power(2,29)=  POWER(2,29)
				Begin
				Select @provacart+= ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and ' + CAST(@ParameterCompany AS NVARCHAR(10)) + '&1<>1'
				End
		

			SELECT @provacart += ',Price.PriceValue,Price.Price)*
			' + CAST(@ExtraIncreaseRate AS NVARCHAR(10)) +' ) *
			iIF(ISNULL(Price.FixedPurchaseCount, 1) > 1, Price.FixedPurchaseCount, iIF( ISNULL(Product.FixedPurchaseCount, 1) = 0, 1, ISNULL(Product.FixedPurchaseCount, 1))) 
			
			
			AS DECIMAL(18,6)) 
			AS Price,
			'
			END

		

		if @ParameterSoftware=0  
		Begin
		SELECT @provacart +='
								0 as Discount1,0 as Discount2,0 as Discount3,0 as Discount4,0 as Discount5,0 as Discount6,'
		end
		else
		begin
			if(@DiscountOption=5 and (@PaymentRecordType=2 or @PaymentRecordType=3 or @PaymentRecordType=4))
			begin

			SELECT @provacart +='
			IIF(' + @DiscountOptionString + ' or  (isnull(Brand.TransferRatio,0)<>0 or isnull(Brand.Ratio,0)<>0 ) ,0,isnull(Discount.Discount1,0)) as Discount1,
			IIF(' + @DiscountOptionString + ' or  (isnull(Brand.TransferRatio,0)<>0 or isnull(Brand.Ratio,0)<>0 ) ,0,isnull(Discount.Discount2,0)) as Discount2,
			IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount3,0)) as Discount3,
			IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount4,0)) as Discount4,
			IIF(' + @DiscountOptionString + '   ,0,isnull(Discount.Discount5,0)) as Discount5, '
	end
			else
			begin
			SELECT @provacart +='
			IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount1,0)) as Discount1,
			IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount2,0)) as Discount2,
			IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount3,0)) as Discount3,
			IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount4,0)) as Discount4,
			IIF(' + @DiscountOptionString + '   ,0,isnull(Discount.Discount5,0)) as Discount5, '
			end
			/* Çağrı Saygılı için yapıldı. Eğer 1 gelirse Discount6 devreye giriyor. NULL yada sıfır ise Discount 6 0 gidiyor. */
			if @ParameterCompany&POWER(2,12)=POWER(2,12)
			BEGIN
			SELECT @provacart +='
			 IIF(' + @DiscountOptionString + '  ,0,isnull(Discount.Discount6,0)) as Discount6,'
			end
			else if @PaymentType=0
			SELECT @provacart +='
			isnull(Discount.Discount6,0) as Discount6, '
			else
			SELECT @provacart +=' 0 as Discount6, '
		end
			DECLARE @SpecialDiscount4Condition NVARCHAR(200) = ''
			if(@ParameterOrder&power(CONVERT(bigint,2),57)=power(CONVERT(bigint,2),57)) /*ferit*/
			begin
			SET @SpecialDiscount4Condition = ' or ISNULL(cartdetail.SpecialDiscount4,0)>0 or ISNULL(cartdetail.SpecialDiscount5,0)>0 '
			end
			SELECT @provacart +='
			IIF('+ @DiscountOptionString +  @SpecialDiscount4Condition+ '  ,0,'+CAST(@CustomerDiscount AS NVARCHAR(100))+' '
			if CAST(@ParameterSoftware AS NVARCHAR)<>0
			SELECT @provacart +='+ ISNULL(Discount.AdditionalDiscount,0) '
			
			SELECT @provacart +=') as Discount7, '


			



		

		
			SELECT @provacart +='
			IIF(' + @DiscountOptionString + '  ,0,iif(Customer.CustomerRole=1,0,' + cast(@CustomerDiscount1 AS NVARCHAR(10)) + ')) as Discount8,
			IIF(' + @DiscountOptionString + '  ,0,iif(Customer.CustomerRole=1,0,' + cast(@CustomerDiscount2 AS NVARCHAR(10)) + ')) as Discount9,'

			
			if @ParameterCompany&power(2,9)=power(2,9) 
				SELECT @provacart += ' 0 AS Discount10, '
				else 
				SELECT @provacart += '
				IIF(' + @DiscountOptionString + ',0,' + cast(@CustomerDiscount3 AS NVARCHAR(10)) + ') AS Discount10, '

			if @ParameterAdmin&power(CONVERT(bigint,2),31)=  power(CONVERT(bigint,2),31)
				SELECT @provacart +=' IIF('  +  @DiscountOptionString + '  ,0,isnull(CompanyBrand.BrandDiscount1,0)) AS Discount11, '
			else
				SELECT @provacart +=' IIF('  +  @DiscountOptionString + '  ,0,0) AS Discount11, '

			SELECT @provacart +=
			cast(@CompanyExtraDiscount AS NVARCHAR(10)) + ' AS Discount12,
			IIF(' + @DiscountOptionString13 + @DiscountOptionString + ',0,cast(isnull(Price.PriceRatio,0) as decimal(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + '))) AS Discount13,'

			if @ParameterAdmin&power(CONVERT(bigint,2),31)=  power(CONVERT(bigint,2),31)
				SELECT @provacart +=' IIF('  +  @DiscountOptionString + '  ,0,isnull(CompanyBrandCategory.BrandDiscount1,0)) AS Discount14, '
			else
				SELECT @provacart +=' IIF('  +  @DiscountOptionString + '  ,0,0) AS Discount14, '
			


				/* marka bazında ödemeye göre artış ve ödeme indirimi @PaymentDiscount */
		
			if @PaymentRecordType=3 or @PaymentRecordType=4
			begin
				SET @provacart +=' cast(((ISNULL(Brand.Ratio, 0)+ 100)/ 100) as decimal(18,6)) as BrandRatio, '
			end
			else if @PaymentRecordType=2
				SET @provacart +=' cast(((ISNULL(Brand.TransferRatio, 0)+ 100)/ 100) as decimal(18,6)) as BrandRatio , '
			else
				SET @provacart +='1 as BrandRatio, '

				
			/* 
				mustafa
					PromotionDiscount alanından gelen değer burada gösteriliyor
			*/
				SELECT @provacart +=' 
			CAST(ISNULL(cartdetail.SpecialDiscount4,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SpecialDiscount4,
			CAST(ISNULL(cartdetail.SpecialDiscount5,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SpecialDiscount5,			
			CAST(ISNULL(cartdetail.SpecialDiscount6,0) as DECIMAL(18,6)) as SpecialDiscount6,'
			/*mustafa promosyon kullanan müşterilerde promosyon (indirim(PromotionDiscount)/fiyat(PromotionPrice)) alanını dolduran kısım */
			
			BEGIN
			SELECT @provacart +='isnull(CartDetail.PromotionDiscount,0) as PromotionDiscount,0 as PromotionPrice,'
			END

			if @ParameterSoftware=0
						 SELECT @provacart +='0 as CompanyDiscountID, '
						 else
						 SELECT @provacart +='ISNULL(Discount.CompanyID,0) as CompanyDiscountID, ' 

		
			
	if  @Trantype<>14  /* @trantype=24 ise */
BEGIN
	
			/* if @ParameterCustomer&4=4 */
			/* BEGIN */
			/* SELECT @provacart +='0 AS RetailPrice,' */
			/* END */
		

		/* Ender samixir de patladı RetailPrice bozulduğu için kapattım */
			/* IF @CurrencyID <> 0 */
		
			/* SELECT @provacart += ' CurrencyRetail.saleprice /@Saleprice * IIF (Price.RetailPrice is null or Price.RetailPrice=0,Price.Price,Price.RetailPrice)  as RetailPrice, ' */
			/* else */
			/* ender kapatım şimdilik performans sıkıntısı olmasın */
					/* SELECT @provacart += ' IIF (Price.RetailPrice is null or Price.RetailPrice=0,Price.Price,Price.RetailPrice) as RetailPrice, ' */
				
					if @ParameterCustomer&512=512
			BEGIN
				SELECT @provacart +='0 AS RetailPrice,'
			END
			else
			begin
			IF @RetailCurrencyID =-1
				SELECT @provacart += ' Currency.saleprice /@Saleprice *'
	
				SELECT @provacart += ' ISNULL(Price.RetailPrice,Price.Price) as RetailPrice,   '

			end

				


				SELECT @provacart +='

				CustomerAddress.AddressDefinition,
				ProductVariation.Barcode,
				Cast(isnull(CartDetail.Active,1) as nvarchar(2)) as Active, '
	
						/* Depoya göre sepete ekle */
						if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
							SELECT @provacart += ' isnull(isnull(stock.Stocknumber,0)-isnull(stock.StocknumberBuffer,0),0) as  Stocknumber, '
						/* Depo Gizleme */
						ELSE IF @ParameterAdmin&POWER(2,22)=POWER(2,22)
							SELECT @provacart += ' tbldepot.Stocknumber, '
						ELSE
							SELECT @provacart += ' isnull(isnull(ProductVariation.Stocknumber,0)-isnull(ProductVariation.StocknumberBuffer,0),0) as  Stocknumber, '


					SELECT @provacart += '

				BrandLanguage.BrandName,

				Brand.CreditCardText as CreditCardText,	
				Brand.TransferText as TransferText,	
				CAST(ISNULL(NULLIF(Product.PackageUnit, 0), 1) AS DECIMAL(18,6)) AS PackageUnit,
				Brand.BrandID as BrandID,
				Brand.Logo as Logo,
				Product.OEM as OEMCode, '
				/* 0 dan farklı ise Discount tablosunda ki iskontoları ekliyor */
				if CAST(@ParameterSoftware AS NVARCHAR)<>0
				SELECT @provacart += 'Discount.Expiry as Expiry,'
				else
				SELECT @provacart += 'NULL as Expiry,'

				/* sepet ürünlerini kendi kurlarıyla göster. */
				IF ((@ParameterOrder & POWER(CAST(2 AS bigint), 56)) = POWER(CAST(2 AS bigint), 56) AND @Trantype = 24)
					SELECT @provacart += '
  					   Currency.CurrencyToken as CurrencyToken,
					   Currency.CurrencyCode as CurrencyCode, 
					'
				else
					SELECT @provacart += '
  					   @CurrencyTokenChanged as CurrencyToken, 
					   @CurrencyCodeChanged as CurrencyCode, 
					'

			   	IF @RetailCurrencyID =-1
				SELECT @provacart += ' @CurrencyTokenChanged as  RetailPriceCurrencyToken,'
				else
				SELECT @provacart += ' CurrencyRetail.CurrencyToken as RetailPriceCurrencyToken,'

			  	SELECT @provacart += '
			   
			   isnull(Product.PackageQuantity,1) as PackageQuantity ,
			   Product.ManufacturerPartNumber,null as CategoryPath,
			   Product.ProductHeight*Product.ProductWidth*Product.ProductDepth*CartDetail.Quantity AS DimensionalWeight,
			   isnull(Product.NotUseInstallment,0) as NotUseInstallment, 0 AS promotionID, '
					   

				SELECT @provacart += '


			   CartDetail.IsItCartPromotion,Product.ByDesi,IIF(ISNULL(Product.PalletQuantity,0)=0,1,Product.PalletQuantity) as PalletQuantity,isnull(Product.ShippingCost,0) as ShippingCost,	Price.PriceID, 
			   CartDetail.ID as CartID, CartDetail.ProductVariationID,Product.VariationID,
			
			   isnull(Product.ProductDesi,0)*CartDetail.Quantity AS ProductDesi,
			   isnull(PackageLanguagePrice.PackageName,
			   PackageLanguage.PackageName) as PackageName,
			   Product.ProductShortCode,
			   isnull(ProductVariation.ProductVariationCode,Product.ProductCode) as ProductCode,
			 	Product.StockTypeID,
			   Product.ProductWeight,
			   cast(isnull(Product.PackageQuantity,1)*isnull(Product.ProductWeight,0)*CartDetail.Quantity as decimal(18,2)) as ProductWeightTotal,
			   ProductVolume,
			   Product.ProductWidth,
			   Product.ProductHeight,
			   Product.ProductDepth,
			   CartDetail.ProductNote,
			   ProductLanguage.ProductShortDescription as ProductShortDescription,
			   ProductLanguage.ProductName,
			   Product.ImageUrl as ProductImageUrl,
			   Productvariation.ProductvariationCode,CartDetail.ParrentProductVariationID,
			   '''' as CartName, 
			
			
			isnull(Cartdetail.PaymentType,0) as PaymentType,
			
				StockTypeLanguage.Name AS StockTypeName,ProductLanguage.FriendlyName as FriendlyUrl , Product.CriticStockNumber,Price.CustomerGroupID 
						, NULL as ProductCount,'''+CAST(@ParameterCustomer AS NVARCHAR(50))+''' as ParameterCustomer, '
						/* Maspar UserAccountID ve ParameterCustomer Versi TempTable a eklendi */

						SELECT @provacart +='
						  Customer.FirstName+'' ''+Customer.LastName as CustomerName,
						  UserAccount.Firstname+'' ''+UserAccount.Lastname as UserAccountName,
						   ISNULL(DepotLanguage.DepotName,Depot.DepotName) AS DepotName ,Depot.DepotID,ProductVariation.VariationValueID1,ProductVariation.VariationValueID2,ProductVariation.VariationField1,CartDetail.ID as CartDetailID,'''' as ExpiryDate
					
					
					'
		/* Sepet ürünlerini kategoriye göre gurupla */

		if @ParameterOrder&power(2,13)=  POWER(2,13)
			/* select @provacart+=',    SUBSTRING(Category.CategoryPath, CHARINDEX('','', Category.CategoryPath)+1, CHARINDEX('','', Category.CategoryPath, CHARINDEX('','', Category.CategoryPath)+1) -  CHARINDEX('','', Category.CategoryPath) -1 ) AS CategoryID, */
   /* CategoryLanguage.Name AS CategoryName ' */

   select @provacart+=',    
ProductCategory.CategoryID AS CategoryID,
CategoryLanguage.Name AS CategoryName '

			  else
			   select @provacart+=', '''' as CategoryID, '''' as CategoryName  ' 

			select @provacart+='   
			,Product.Field1,
			Product.Field2,
			Product.Field3,
			Product.Field4,
			Product.Season,
			Product.ProductionDate,
			
			'

END /* trantype=24 */
 /* if @SearchText is not null */
	/* begin */
	/* select @provacart+=' */
	/* '''+@SearchText+''', */
	/* ' */
	/* end */

				 select @provacart+='	
					Currency.'+@PriceBy+' AS ExchangePrice
					from
						Product WITH (NOLOCK) 
						INNER JOIN ProductLanguage with (nolock) ON Product.ProductID = ProductLanguage.ProductID AND ProductLanguage.LanguageCode='''+CAST(@LanguageCode AS NVARCHAR(10))+'''
						INNER JOIN CartDetail with (nolock) ON CartDetail.ProductID=Product.ProductID


						INNER JOIN ProductVariation with (nolock) ON ProductVariation.ProductVariationID = CartDetail.ProductVariationID '
				/* Depot Gizleme */

		


				IF @ParameterAdmin&power(2,22)=  POWER(2,22) 
				BEGIN
						select @provacart+='	
								INNER JOIN (SELECT '
	
						select @provacart+='			
								SUM(isnull(StockNumber,0))-sum(isnull(stocknumberBuffer,0)) AS StockNumber, '
				
						select @provacart+='			
								stock.ProductVariationID FROM Stock with (nolock)
								INNER JOIN depot with (nolock) ON Depot.DepotID=stock.DepotID
								left join DepotLanguage WITH (NOLOCK) ON Depot.DepotID = DepotLanguage.DepotID and DepotLanguage.LanguageCode = '''+@LanguageCode+''' 
								LEFT JOIN CompanyBrand  with (nolock)  ON  Depot.DepotID = CompanyBrand.DepotID  '

										IF not CAST(@CompanyID AS NVARCHAR(50)) is null
										select @provacart+='	and CompanyBrand.CompanyID='''+CAST(@CompanyID AS NVARCHAR(50))+''''

								IF @UserAccountID IS NULL  or @ParameterAdmin&power(CONVERT(bigint,2),33)=power(CONVERT(bigint,2),33)	
									select @provacart+='	WHERE CompanyBrand.DepotID IS NULL '
								
								select @provacart+='	GROUP BY Stock.ProductVariationID '
								
								select @provacart+='
								) AS tbldepot ON tbldepot.	ProductVariationID=CartDetail.ProductVariationID '
					END

				/* 
				mustafa
					left join ile Promotions ve PromotionDetail Tabloları bağlandı.
					bu bağlantıda hem sepet indirimi hem de sepetteki ürün miktarına göre indirim uygulayabilmmek için "OR" kullanıldı
				*/

	select @provacart+='	LEFT JOIN Customer with (nolock) ON CartDetail.CustomerID = Customer.CustomerID
	LEFT OUTER JOIN  Company with (nolock) ON Customer.CompanyID = Company.CompanyID  
	INNER JOIN Price with (nolock) ON CartDetail.PriceID=Price.PriceID 
	INNER JOIN Currency ON Currency.CurrencyID = Price.CurrencyID
	LEFT JOIN Brand with (nolock) ON Product.BrandID=Brand.BrandID	
	'

				 If @Trantype<>14
				BEGIN
				select @provacart+='		
				INNER JOIN StockTypeLanguage with (nolock) ON Product.StockTypeID = StockTypeLanguage.StockTypeID 
				AND StockTypeLanguage.LanguageCode='''+@LanguageCode+''' 
				
				LEFT JOIN BrandLanguage  with (nolock) on BrandLanguage.BrandID=Brand.BrandID AND BrandLanguage.languagecode='''+CAST(@LanguageCode AS NVARCHAR(10))+''' 
				LEFT OUTER JOIN UserAccount with (nolock) ON CartDetail.UserAccountID=UserAccount.UserAccountID
				LEFT JOIN  CustomerAddress with (nolock) ON CartDetail.CustomerAddressID=CustomerAddress.CustomerAddressID 
				LEFT JOIN Currency as CurrencyRetail ON CurrencyRetail.CurrencyID=ISNULL(Price.RetailPriceCurrencyID,Currency.CurrencyID)
				LEFT JOIN PackageLanguage with (nolock) on PackageLanguage.PackageID=Product.PackageID AND PackageLanguage.LanguageCode='''+@LanguageCode+'''
				LEFT JOIN PackageLanguage  as PackageLanguagePrice WITH (NOLOCK) on PackageLanguagePrice.PackageID=Price.PackageID AND PackageLanguagePrice.LanguageCode='''+@LanguageCode+''' 
				left join Depot with (nolock) on Depot.DepotID=CartDetail.DepotID
				
								left join DepotLanguage WITH (NOLOCK) ON Depot.DepotID = DepotLanguage.DepotID and DepotLanguage.LanguageCode = '''+@LanguageCode+''' '
				/*Depoya göre sepete ekleme*/
				if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
				SELECT @provacart += 'left join Stock with (nolock) on Stock.ProductID=CartDetail.ProductID and Stock.DepotID=CartDetail.DepotID '

				END
/*
	MUSTAFA
	ENDER BEYDEN GELEN İSTEK ÜZERİNE HEP CAZİP İÇİN YAPILDI.
	HEM CUSTOMER HEMDE GENEL ATALI İNDİRİMLERDE ÖNCE CUSTOMER İNDİRİMİ ALMASI İÇİN
*/
IF @ParameterSoftware <> 0 
BEGIN
	IF @ParameterAdmin & POWER(2, 30) = POWER(2, 30)
	BEGIN
		SELECT @provacart += ' OUTER APPLY (
								SELECT TOP 1 Discount.*
								FROM Discount WITH (NOLOCK)
								LEFT JOIN ProductDiscount AS PD1 WITH (NOLOCK)
									ON PD1.ProductDiscountID = Discount.ProductDiscountID
								LEFT JOIN ProductDiscount AS PD2 WITH (NOLOCK)
									ON PD2.ProductDiscountID = Discount.ProductDiscountID2
								LEFT JOIN CustomerDiscount AS CD WITH (NOLOCK)
									ON CD.CustomerDiscountID = Discount.CustomerDiscountID
								WHERE ISNULL(Product.ProductDiscountID, 0) = IIF(ISNULL(Discount.ProductDiscountID2, 0) <> 0, ISNULL(Discount.ProductDiscountID, ISNULL(Product.ProductDiscountID, 0)), ISNULL(Discount.ProductDiscountID, 0))
									AND ISNULL(Discount.ProductDiscountID2, 0) = IIF(ISNULL(Product.ProductDiscountID2, 0) <> 0, ISNULL(Product.ProductDiscountID2, 0), 0)
									AND ISNULL(Discount.CompanyID, 0) = IIF(ISNULL(Discount.CompanyID, 0) <> 0, ' + CAST(@CompanyID AS NVARCHAR) + ', ISNULL(Discount.CompanyID, 0))
									AND ISNULL(Discount.CustomerDiscountID, 0) = IIF(ISNULL(Discount.CustomerDiscountID, 0) <> 0,
										IIF(ISNULL(Discount.CompanyID, 0) <> 0, ISNULL(Discount.CustomerDiscountID, 0), ' + CAST(@CustomerDiscountID AS NVARCHAR) + '),
										ISNULL(Discount.CustomerDiscountID, 0))
									AND (
										ISNULL(LTRIM(RTRIM(PD1.ProductDiscountShortName)), '''') = ''''
										OR PD1.ProductDiscountShortName IS NOT NULL
									)
									AND (
										ISNULL(LTRIM(RTRIM(PD2.ProductDiscountShortName)), '''') = ''''
										OR PD2.ProductDiscountShortName IS NOT NULL
									)
									AND (
										ISNULL(LTRIM(RTRIM(CD.CustomerDiscountShortName)), '''') = ''''
										OR CD.CustomerDiscountShortName IS NOT NULL
									)'

		IF @ParameterAdmin & POWER(CONVERT(BIGINT, 2), 36) = POWER(CONVERT(BIGINT, 2), 36)
		BEGIN
			SELECT @provacart += ' AND Discount.PaymentRecordID = ' + CAST(@PaymentRecordType AS NVARCHAR)
		END

		SELECT @provacart += ' ORDER BY Discount.DiscountID DESC
							 ) AS Discount '
	END
	ELSE
	BEGIN
		SELECT @provacart += ' OUTER APPLY (
								SELECT TOP 1 d.*
								FROM discount d WITH (NOLOCK)
								INNER JOIN CustomerDiscount cd WITH (NOLOCK)
									ON cd.CustomerDiscountID = d.CustomerDiscountID
								INNER JOIN ProductDiscount pd WITH (NOLOCK)
									ON pd.ProductDiscountID = d.ProductDiscountID
								LEFT JOIN ProductDiscount pd2 WITH (NOLOCK)
									ON d.ProductDiscountID2 IS NOT NULL
									AND pd2.ProductDiscountID = d.ProductDiscountID2
								INNER JOIN customer c WITH (NOLOCK)
									ON c.CustomerDiscountID = cd.CustomerDiscountID
								INNER JOIN product p WITH (NOLOCK)
									ON p.ProductDiscountID = pd.ProductDiscountID
									AND p.ProductID = Product.ProductID
									AND (
										ISNULL(d.ProductDiscountID2, 0) = 0
										OR p.ProductDiscountID2 = d.ProductDiscountID2
									)
								WHERE (
										d.CustomerDiscountID = ' + CAST(@CustomerDiscountID AS NVARCHAR) + '
										OR d.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) + '
									)'

		IF @ParameterAdmin & POWER(CONVERT(BIGINT, 2), 36) = POWER(CONVERT(BIGINT, 2), 36)
		BEGIN
			SELECT @provacart += ' AND d.PaymentRecordID = ' + CAST(@PaymentRecordType AS NVARCHAR)
		END

		SELECT @provacart += ' ORDER BY CASE 
										WHEN d.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) + ' THEN 0
										ELSE 1
									 END
							 ) AS Discount '
	END
END		
				  
		if @ParameterOrder&power(2,13)=  POWER(2,13)               
		SELECT @provacart +='                                                     
		LEFT JOIN ProductCategory WITH (NOLOCK)
		ON Product.ProductID = ProductCategory.ProductID
		LEFT JOIN Category WITH (NOLOCK)
		ON  ProductCategory.categoryID = Category.CategoryID
		/*LEFT JOIN  CategoryLanguage WITH (NOLOCK)
		ON CategoryLanguage.CategoryID =  SUBSTRING(Category.CategoryPath, CHARINDEX('','', Category.CategoryPath)+1, CHARINDEX('','', Category.CategoryPath, CHARINDEX('','', Category.CategoryPath)+1) -  CHARINDEX('','', Category.CategoryPath) -1 ) AND CategoryLanguage.LanguageCode = '''+CAST(@LanguageCode AS NVARCHAR(10))+''' */

		LEFT JOIN  CategoryLanguage WITH (NOLOCK)
ON CategoryLanguage.CategoryID = ProductCategory.CategoryID
AND CategoryLanguage.LanguageCode = '''+CAST(@LanguageCode AS NVARCHAR(10))+'''
		'


				 IF @CartID IS NOT NULL AND @CartID!=0 and @CartID!=-1
				 SET @provacart+= ' INNER JOIN 
	(	select ID,CustomerID,null as productID from cart (nolock)
		union all
		select cartID,CustomerID,productID from CartDetail (nolock)
		where CartID not in (select ID from Cart (nolock))
	) Cart ON Cart.ID = CartDetail.CartID and Cart.CustomerID = CartDetail.CustomerID and Cart.productID=CartDetail.ProductID '
	
			/* Ürün Gizleme */
			if @ParameterAdmin&power(2,20)=  POWER(2,20)
				Begin
				SELECT @provacart += ' Left join CompanyBrand as CompanyBrandProduct with (nolock) on Product.ProductID=CompanyBrandProduct.ProductID AND CompanyBrandProduct.CompanyID = ' + CAST(@CompanyID AS NVARCHAR)   
				
				End

			/* Firma Bazında Marka veya Categori indirmi veya Marka Gizleme */

			if @ParameterAdmin&power(2,19)=  POWER(2,19) or @ParameterAdmin&power(CONVERT(bigint,2),31)=power(CONVERT(bigint,2),31)
				Begin
					SELECT @provacart += ' Left join CompanyBrand with (nolock) on Product.BrandID=CompanyBrand.BrandID AND CompanyBrand.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) 
					SELECT @provacart += 'LEFT join  (
					select CompanyBrand.BrandDiscount1,ProductCategory.ProductID from CompanyBrand  (nolock)
					INNER JOIN ProductCategory (nolock) ON ProductCategory.CategoryID = CompanyBrand.CategoryID AND CompanyBrand.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) + '
					) as CompanyBrandCategory on  Product.ProductID=CompanyBrandCategory.ProductID '
				End
			 
			

		SET @provacart+=' WHERE Product.Deleted=0 and Product.Active=1  '

		IF @Trantype=14
                SET @provacart+=' and ISNULL(CartDetail.Active,1)=1 '  /* Sepete aktifler içinm topam hesaplamalı, ancak 24 te hepsini görmeli. */

			/*MASPAR, Eğer Customer Admin ise Tüm carilerin sepetini görecek. Bu nedenle CompanyID ile select yapılıyor. Değil ise CustomerID
			Tüm sepeti görür*/
			if @ParameterCustomer=POWER(2,8)
				begin
					SET @provacart+='AND CartDetail.CompanyID='''+CAST(@CompanyID AS NVARCHAR(50))+''' '
				end
				else
				begin
					SET @provacart+=' AND CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
				'
				/*MASPAR Cartdetail de UseraccountID filtresi koydum. Eğer Temsilci CartAdmin olmayan bir kullanıcı ile giriyorsa kendi eklediği ürünleri görebiliyor. CartAdmin kullanıcı ile girer ise tüm sepeti görebilecek. Müşteri temsilcisi değil ise ve CartAdmin değil ise sadece kendi eklediği ürünleri görebiliyor.*/
					if (@DBName='b2bmaspar' or @DBName='demo3') and not @UserAccountID is null
						SET @provacart+=' and CartDetail.UserAccountID='''+CAST(@UserAccountID AS NVARCHAR(50))+''' '
				end

			/* IF @CartType IS NOT NULL AND @CartType<>0 */
				/* SET @provacart+=' and cartdetail.CartType= '''+cast( isnull(@CartType,0) as nvarchar(100))+''' ' */
			/* ELSE */
				/* SET @provacart+=' AND isnull(CartDetail.CartType,0)=0 ' */

			

			SET @provacart+=' and isnull(cartdetail.CartType,0)= '''+cast( isnull(@CartType,0) as nvarchar(100))+''' '

			/* Set @provacart+=' and isnull(Cartdetail.OrderID,0)=0 )provacart' */
            Set @provacart+=' and isnull(Cartdetail.OrderID,0)=0 '
            /* Kur filtresi: @CurrencyIDFilter<>0 ise sadece o kurdaki ürünler (sadece 24 ve 240) */
            IF ISNULL(@CurrencyIDFilter,0) <> 0 AND @Trantype IN (24,240)
				SET @provacart += ' AND Price.CurrencyID = ' + CAST(@CurrencyIDFilter AS NVARCHAR(10)) + ' '
                 
		    /* Ürün filtresi: @ProductIdList doluysa sadece bu ürünler (sadece 14)
		       [SQLi] @ProductIdList yukarıda yalnızca rakam/virgül içerecek şekilde doğrulandı */
            IF @ProductIdList IS NOT NULL AND @Trantype = 14
                SET @provacart += ' AND CartDetail.ProductID IN (SELECT TRY_CAST(value AS INT) FROM STRING_SPLIT(''' + @ProductIdList + ''', '','')) '
                        
            Set @provacart+=' )provacart'			


end
/* provacart bitiş */


			SELECT @SQLURUN +='
			USE ' + QUOTENAME(@DBName) + '; 
			'
						if @PaymentMethodID<>0
				SELECT @SQLURUN +='
					DECLARE @PaymentDiscount float=0
					select @PaymentDiscount=ISNULL(Discount1,0)  from paymentMethod (nolock) where ID='+cast(ISNULL(@PaymentMethodID,1) as nvarchar(5))
		
				/* [SQLi] @CouponCode tırnakları kaçışlanarak eklenir */
				/* GEREKSİZ: @CouponCode bu dinamik SQL içinde tanımlanıyor ama hiç kullanılmıyor.
				   Tırnaklar kaçışlandığı için güvenli. */
				SELECT @SQLURUN +='


			DECLARE @CouponCode NVARCHAR(250)=N'''+REPLACE(isnull(CAST(@CouponCode AS NVARCHAR(250)),''), '''', '''''') +'''
			DECLARE @CustomerDiscount float=0
			DECLARE @CompanyExtraDiscount float=0
			DECLARE @ParameterCompany int=0
			DECLARE @NoTax bit=0


			DECLARE @CustomerGroupDiscount float=0
			DECLARE @CustomerGroupID int=0

			/*DECLARE @CurrencyID int = ' + ISNULL(CAST( @CompanyCurrencyID AS NVARCHAR(2)),CAST(@DefaultCurrencyID AS NVARCHAR(2))) + ' */
            DECLARE @CurrencyID int = ' + CAST(
            CASE
				WHEN @Trantype = 240 AND ISNULL(@CurrencyIDFilter, 0) <> 0
				THEN @CurrencyIDFilter
				ELSE ISNULL(@CompanyCurrencyID, @DefaultCurrencyID)
            END AS NVARCHAR(10)) + '

			DECLARE @TaxInRatio int=' + CAST(@TaxInRatio AS NVARCHAR(2)) + '
			DECLARE @CustomerIncreaseRate decimal(18,6)=1
			DECLARE @Saleprice decimal(18,6),@PosSaleprice decimal(18,6)
			DECLARE @CurrencyTokenChanged NVARCHAR(3),@PosCurrencyTokenChanged NVARCHAR(3)
			DECLARE @CurrencyCodeChanged NVARCHAR(3),@PosCurrencyCodeChanged NVARCHAR(3)
			DECLARE @CustomerDiscount3 decimal(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')
			DECLARE @CartLimit decimal(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')
		
			set @NoTax='+cast(@NoTax as nvarchar)+'
			
			SELECT @Saleprice=saleprice,@CurrencyTokenChanged=CurrencyToken, @CurrencyCodeChanged=CurrencyCode from Currency (nolock) where CurrencyID=@CurrencyID
			Set @PosSaleprice=@Saleprice  /*Varsayılan bu olsun havale olunca PosSale price null gelmesin */
			Set @PosCurrencyTokenChanged=@CurrencyTokenChanged
			Set @PosCurrencyCodeChanged=@CurrencyCodeChanged
		
			'

			

				



			


			DECLARE @ShopproMain nvarchar(100)
		set @ShopproMain=(SELECT db_name())
end
IF @Trantype=24 or @Trantype=14 
BEGIN
	
		if  @Trantype<>14  /* @trantype=24 ise */
		BEGIN




			if @ParameterCompany&power(2,9)=power(2,9)
		SELECT @SQLURUN +='
						/*Sepet limit parametresi*/
						/*Eğer sepet toplam tutar sepet limitinden fazla ise iskonto yapıyor. Ödeme tipine göre indirim oluyor
						CustomerDiscount3=0 olmalı burası sepet toplamını sağlıyprsa aktif oluyor
						Her girdiğinde tekrar hesaplamalı
						*/
						
						
						declare @CartTotal decimal(18,2)
						exec '+QUOTENAME(DB_NAME())+'.dbo._FrontProcCart @DBName=N'''+@DBName+''',@Trantype=14,@ApplyDiscount =1,@ParameterCompany='+CAST(@ParameterCompany AS NVARCHAR(50))+',@ParameterProduct='+CAST(@ParameterProduct AS NVARCHAR(50))+',@ParameterOrder='+CAST(@ParameterOrder AS NVARCHAR(50))+',@ParameterCustomer='+CAST(@ParameterCustomer AS NVARCHAR(50))+',@ParameterAdmin='+CAST(@ParameterAdmin AS NVARCHAR(50))+',@CustomerDiscountID='+CAST(@CustomerDiscountID AS NVARCHAR(50))+',@ParameterSoftware='+CAST(@ParameterSoftware AS NVARCHAR(50))+',@CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''',@LanguageCode='''+CAST(@LanguageCode AS NVARCHAR(50))+''',@CustomerGroupID='+cast(@CustomerGroupID as nvarchar)+',@PriceBy='''+cast(@PriceBy as nvarchar(50))+''',@CurrencyID='+cast(@CurrencyID as nvarchar)+',@CurrencyIDToChange='+cast(isnull(@CurrencyIDToChange,0) as nvarchar)+',@CartTime='''+cast(ISNULL(@CartTime,0) as nvarchar(2))+''',@UsePromotion='+cast(isnull(@UsePromotion,0) as nvarchar)+',@DiscountOption=0,@PriceDecimal=2,@CompanyID='+cast(isnull(@CompanyID,0) as nvarchar)+',@TaxInRatio=0,@Islogin=1,@CustomerDiscount='+cast(isnull(@CustomerDiscount,0) as nvarchar)+',@CustomerGroupDiscount='+cast(isnull(@CustomerGroupDiscount,0) as nvarchar)+',@NoTax=0,@CustomerDiscount1='+cast(isnull(@CustomerDiscount1,0) as nvarchar)+',@CustomerDiscount2='+cast(isnull(@CustomerDiscount2,0) as nvarchar)+',@CustomerDiscount3=0,@ProductSQLType='''+cast(isnull(@ProductSQLType,'4') as nvarchar(2))+''',@DepotID=0,@UseCurrencyType='''+cast(isnull(@UseCurrencyType,'1') as nvarchar(10))+''',@CurrencyPriceType='''+cast(isnull(@CurrencyPriceType,1) as nvarchar(20))+''',@24To14=1,@PaymentMethodID='+cast(ISNULL(@PaymentMethodID,1) as nvarchar(5))+',@CartTotal = @CartTotal OUTPUT;
					


						if(@CartTotal is null)
						begin
						set @CartTotal = (select top(1)  cast(isnull(CartTotalTemp,0) as decimal(18, 6)) from CartDetail (nolock) where CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''')
						end
						
						if @CartTotal>=(select isnull(CartLimit,0) from company (nolock) where Company.CompanyID = ''' + CAST(@CompanyID AS NVARCHAR(50)) + ''')
					
							UPDATE Cartdetail SET SpecialDiscount4='+cast(isnull(@CustomerDiscount3,0) as nvarchar)+' WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
						else
							UPDATE Cartdetail SET SpecialDiscount4=NULL  WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''''
		/* 
			mustafa
				eğer promosyon limiti aşılırsa hata verip promosyonu pasif hale getirmesi için eklendi.(Errmsg kısmı)
				diğer kısımda ise cartDetail tablosundaki PromotionDiscount alanına promosyon indirim yüzdesini atıyor.

		*/
			if @ParameterCompany&POWER(2,12)=POWER(2,12)
			BEGIN
			
				SELECT @SQLURUN+='	
			USE ' + QUOTENAME(@DBName) + '

				'

SELECT @SQLURUN+='

			declare @Errmsg nvarchar(max)

			set @Errmsg=
				(
					SELECT 
						STUFF((
							SELECT DISTINCT '','' + CAST(PromotionDetail.ProductID AS NVARCHAR)
							FROM Promotions (nolock)
							INNER JOIN PromotionDetail (nolock) ON PromotionDetail.PromotionID = Promotions.PromotionID
							INNER JOIN CartDetail (nolock) ON CartDetail.ProductID = PromotionDetail.ProductID
								AND CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
							WHERE UsedQuantity > PromotionCount
								AND Promotions.Active = 1
							FOR XML PATH(''''), TYPE
						).value(''.'', ''NVARCHAR(MAX)''), 1, 1, '''')
				
				) '
					
SELECT @SQLURUN+='			if isnull(@Errmsg,'''')<>''''
								begin
							
							
							
							update promotions set active=0 where promotionID in
									(
										SELECT DISTINCT promotions.PromotionID
							FROM Promotions (nolock)
							INNER JOIN PromotionDetail (nolock) ON PromotionDetail.PromotionID = Promotions.PromotionID
							INNER JOIN CartDetail (nolock) ON CartDetail.ProductID = PromotionDetail.ProductID
								AND CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
							WHERE UsedQuantity > PromotionCount
								AND Promotions.Active = 1
									)  '
SELECT @SQLURUN+='
								UPDATE Product
								SET MainProducts = MainProducts - 128, UpdateLucene = 1
								FROM Product(NOLOCK)
								INNER JOIN PromotionDetail(NOLOCK) ON Product.ProductID = PromotionDetail.ProductID
								INNER JOIN Promotions(NOLOCK) ON Promotions.PromotionID = PromotionDetail.PromotionID
								WHERE Promotions.Active = 0
									AND (MainProducts & POWER(2, 7)) = POWER(2, 7)

									set @Errmsg += '' Kodlu ürünlerin iskontosu bitmiştir. Lütfen sayfayı güncelleyip fiyatı kontrol ediniz.'';

									throw 50000,@Errmsg,1
									set @Errmsg = null


					
					
								end '
									
							end
			END

if  @Trantype=14
BEGIN



SET @SQLURUN+= '  DECLARE @RatioLimit float=0, @PosManagementRatio float=0,@PosManagementRatioDiscount float=0, @ShippingTotal float =0 , @FreeShippingMinPrice float =0,@CartTotal float=0, @DesiPrice float=0'


If isnull(@DeliveryCustomerAddressID,0)<>0
begin
SET @SQLURUN+=  '
	
		SELECT @DesiPrice=SUM(ISNULL(TBL.price,0)) FROM 
	(SELECT	 (cartdetail.quantity * (SELECT	  ISNULL(Price, 0)	FROM ShippingPrice (nolock)	WHERE CountryID = (SELECT	  CountryID
	FROM CustomerAddress (nolock) WHERE CustomerAddressID = ' + CAST(@DeliveryCustomerAddressID AS NVARCHAR(50)) + ') AND (ISNULL(product.ProductDesi, 0)) BETWEEN MinDesi AND MaxDesi '
IF 	ISNULL(@ShippingCompanyID,0)<>0
BEGIN
	SET @SQLURUN+=  'and ShippingCompanyID = ' + CAST(@ShippingCompanyID AS NVARCHAR(50)) + ' '
END


SET @SQLURUN+=  ')) as price
	FROM cartdetail (nolock) INNER JOIN product (nolock) ON Product.ProductID = cartdetail.ProductID WHERE CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''') TBL
	
	'
end
if  isnull(@ShippingCompanyID,0)<>0
		SET @SQLURUN+= ' select @FreeShippingMinPrice=FreeShippingMinPrice* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1),	@ShippingTotal=
			Case ISNULL(ShippingCalculationTypeID,1)
  when 1 then
    cast(isnull(@DesiPrice,0)*(1+ isnull(TaxRatio ,0)/100)* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1) as decimal (18,2))
			
  else
cast(isnull(FixedPrice,0)*(1+ isnull(TaxRatio ,0)/100)* cast(Currency.saleprice as decimal(18,6)) /isnull(@Saleprice,1) as decimal (18,2))
			

  End 
			FROM            .dbo.ShippingCompany (nolock)
			inner join Currency (nolock) on ShippingCompany.CurrencyID=Currency.CurrencyID
			where   ShippingCompany.Active=1 and ID='+CAST(@ShippingCompanyID AS NVARCHAR(50)) + ' '

			


	if isnull(@PosManagementRatioID,0)<>0
		SET @SQLURUN+= ' 
		Select @RatioLimit=PosManagementRatio.RatioLimit ,@PosManagementRatio=PosManagementRatio.Ratio ,@PosManagementRatioDiscount=PosManagementRatio.Discount,@PosSaleprice=saleprice,@PosCurrencyTokenChanged=Currency.CurrencyToken
	,@PosCurrencyCodeChanged=Currency.CurrencyCode
		FROM PosManagement  (nolock)
Inner join  _TestShopproMain.dbo.Bank (nolock) on _TestShopproMain.dbo.Bank.BankID=PosManagement.BankID 
INNER JOIN '+QUOTENAME(@DBName)+'.dbo.PosManagementRatio (nolock) ON PosManagementRatio.PosManagementID = PosManagement.ID
INNER JOIN '+QUOTENAME(@DBName)+'.dbo.Currency (nolock) ON PosManagement.PosCurrencyID=Currency.CurrencyID
	WHERE PosManagementRatio.ID='+CAST(@PosManagementRatioID AS NVARCHAR) 

		BEGIN
			SET @SQLURUN+= '
	
			SELECT 
			@CartTotal= @Saleprice/@PosSaleprice  *
		SUM(
			cast(Quantity* ((IIF(@NoTax = 1, 0, TaxRatio) + 100) / 100) *
			Price * (1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100) * (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100)* (1 - PromotionDiscount / 100)*  (1 - CartDiscount / 100) *BrandRatio  AS DECIMAL(18,2)))
			 '
		END

		/*  Ender @Trantype=14 için  (1 - @PaymentDiscount / 100)*   eklemiyoruz çünkü ödeme serivisi ödeme iskontosnu hesaplıyor. çift indirim olur

		*/
	
END
ELSE
BEGIN

			select @SQLURUN+='
			 SELECT Null as UserAccountID,VariationCode1,VariationCode2,VariationDescription1,VariationDescription2,AddressDefinition,FriendlyUrl,'''' as FriendlyName,0 as OptionPrice,CriticStockNumber,Barcode,Active, StockNumber,BrandName,BrandID,Logo,OEMCode,Expiry,'


select @SQLURUN+='
			cast(Discount1 as Float) as Discount1,
			 cast(Discount2 as Float) as Discount2,
			 cast(Discount3 as Float) as Discount3,
			 cast(Discount4 as Float) as Discount4,
			 cast(Discount5 as Float) as Discount5,
			 cast(Discount6 as Float) as Discount6,
			 cast(Discount7 as Float) as Discount7,
			 cast(Discount8 as Float) as Discount8,
			 cast(Discount9 as Float) as Discount9,
			 cast(Discount10 as Float) as Discount10,
			 cast(Discount11 as Float) as Discount11,
			 cast(Discount12 as Float) as Discount12,
			 cast(Discount13 as Float) as Discount13,
			 cast(Discount14 as Float) as Discount14,
			 cast(SpecialDiscount4 as Float) as SpecialDiscount4,
			 cast(SpecialDiscount5 as Float) as SpecialDiscount5,
			 cast(SpecialDiscount6 as Float) as SpecialDiscount6,
			 cast(PromotionDiscount as Float) as PromotionDiscount,
			 cast(CartDiscount AS FLOAT) AS CartDiscount,'


			select @SQLURUN+=' BrandRatio ,CurrencyToken ,isnull(RetailPrice,0) as  RetailPrice,cast(isnull(Price, 0) as decimal(18,2)) AS PriceNormal, RetailPriceCurrencyToken ,  '
			
	
	 begin
select @SQLURUN+=' PackageQuantity , '

	 end




select @SQLURUN+='  FixedPurchaseCount ,ManufacturerPartNumber ,PROVACART.ProductID  ,DimensionalWeight ,NotUseInstallment ,promotionID ,IsItCartPromotion,ByDesi,IIF(ISNULL(PalletQuantity,0)=0,1,PalletQuantity) as PalletQuantity,ShippingCost,PriceID,CartID,ProductVariationID,PROVACART.VariationID,TaxRatio,ProductDesi,PackageName,ProductShortCode,ProductCode,StockTypeID,
			 CAST(ISNULL(ProductWeight,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as ProductWeight,
			 CAST(ISNULL(ProductVolume,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as ProductVolume,
			 ProductWidth,ProductHeight,ProductDepth'
			 /*
				mustafa

				Ankafood için yapılan sepette koli adedi göstermesi için konuldu
			*/
			
			 begin
			 select @SQLURUN+=' ,Quantity ,'
			end
			 
			 select @SQLURUN+=' ProductCount,ProductNote,ProductShortDescription,ProductName + '' '' + isnull(VariationDescription1,'''') + '' '' + isnull(VariationDescription2,'''') + isnull('' '' + CAST(VariationField1 AS NVARCHAR(500)),'''')  as ProductName , VariationField1, 
			 '

			 /* mustafa eğer iskonto tipi sabit fiyat ise iskonto yerine belirlenen fiyatın getirilmesi için case when koyuldu   "PriceWithOrWithoutTax" bölümü */
		BEGIN
			select @SQLURUN+='
			  Cast(isnull ( Price * Cast((1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100) * (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100) * BrandRatio * (1 - PromotionDiscount / 100)* (1 - @PaymentDiscount / 100)   as decimal(18,6)),0)  '

			  
									IF  @ParameterOrder&power(2,16)<>  POWER(2,16)
								Begin
									SELECT @SQLURUN +='*(TaxRatio+100)/100 ' 
								End
		

						

			  select @SQLURUN+='
			 as DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as PriceWithOrWithoutTax , '
		END

			SELECT @SQLURUN += ' CAST((ISNULL(RetailPrice,0)'
								IF   @ParameterOrder&power(2,16)=  POWER(2,16)
								Begin
									SELECT @SQLURUN +='*(TaxRatio+100)/100 ' 
								End

						SELECT @SQLURUN += ' )AS DECIMAL(18,' + CAST(@PriceDecimal AS NVARCHAR(1)) + ')) as RetailPriceWithOrWithoutTax,'


			  select @SQLURUN+='
			  iif((SELECT TOP 1
				ImageUrl
			  FROM ProductImages WITH (NOLOCK)
			  WHERE ISNULL(VariationValueID, 0) = ISNULL(tbl1.VariationvalueID, 0)
			  AND ProductID = PROVACART.ProductID
			  ORDER BY SortNo)
			  IS NULL, PROVACART.ProductImageUrl, (SELECT TOP 1
				ImageUrl
			  FROM ProductImages WITH (NOLOCK)
			  WHERE ISNULL(VariationValueID, 0) = ISNULL(tbl1.VariationvalueID, 0)
			  AND ProductID = PROVACART.ProductID
			  ORDER BY SortNo)
			  ) AS ImageUrl,
			 
			 ProductvariationCode,ParrentProductVariationID, '
			 
		
		if @ParameterCustomer&4=4
		begin
		 select @SQLURUN+=' 0 as GeneralTotal,'
		end
		else 
		begin
		 select @SQLURUN+='

			 cast(isnull(Quantity*ActualPrice* ExchangePrice /isnull(@Saleprice,1) *' + CAST(@ExtraIncreaseRate AS NVARCHAR(10)) +',0) '


			  select @SQLURUN+='
			 AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as GeneralTotal, '

		end

				BEGIN
				SELECT	@SQLURUN+='Cast(isnull ( Price * Cast((1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100) * (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100)* (1 - PromotionDiscount / 100)* (1 - @PaymentDiscount / 100) *iif(BrandRatio=0,1,BrandRatio) as decimal(18,6)),0)
									as DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as Price ,'
				END
			
		BEGIN
			select @SQLURUN+='			 
				cast(isnull(Price * Cast((1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100)* (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100)* (1 - PromotionDiscount / 100)* (1 - @PaymentDiscount / 100)* (1 - CartDiscount / 100)*iif(BrandRatio=0,1,BrandRatio) *(TaxRatio)/100 as decimal(18,6)),0)AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))
			as UnitTaxPrice,
			isnull(RetailPrice,0)*TaxRatio/100 as UnitTaxRetailPrice,
			StockTypeName,
				cast(isnull(Price * 
				Cast(Quantity*(1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100)* (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100)* (1 - PromotionDiscount / 100)* (1 - @PaymentDiscount / 100)* (1 - CartDiscount / 100)*iif(BrandRatio=0,1,BrandRatio)as decimal(18,6)),0) AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))
			as SubTotalPrice,
				cast(isnull(Price * 	Cast(Quantity*(1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100)* (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100)* (1 - PromotionDiscount / 100)* (1 - @PaymentDiscount / 100)* (1 - CartDiscount / 100)*iif(BrandRatio=0,1,BrandRatio) *(TaxRatio)/100 as decimal(18,6)),0) AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))
			as SubTaxPrice ,'
		END
			select @SQLURUN+=' 
			 PaymentType,CustomerName,UserAccountName,DepotName,DepotID,ParameterCustomer  '
			
	
			 /*MASPAR UserAccountID Sepet sayfasında gönderildi. İsmail Bey burada ki bilgiye göre Info hargi gösterecek.
			 MASPAR CartAdmin verisi sepet sayfasında gönderildi. Burada ki veriye göre Sipariş Ver Butonu aktif-pasif olacak.
			 Power (2,13) Johnfrank için yapıldı. Kategori bazlı sepet gösteriyor*/

			
			
			   select @SQLURUN+='	
			  ,
			isnull(PROVACART.CategoryID,0) as CategoryID,
	
		 CategoryName,
			ExpiryDate,
			Field1,
			Field2,
			Field3,
			Field4,
			Season,
			ProductionDate,
			CreditCardText,
			TransferText,
			PackageUnit,
(SELECT distinct COUNT(*) OVER () FROM cartdetail (nolock) where customerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''''
+ CASE WHEN ISNULL(@CurrencyIDFilter,0) <> 0
       THEN ' AND PriceID IN (SELECT PriceID FROM Price (nolock) WHERE CurrencyID = ' + CAST(@CurrencyIDFilter AS NVARCHAR(10)) + ')'
       ELSE '' END
+ ') as TotalHits
			  '
END 
	SELECT @SQLURUN += @provacart





	if  @Trantype<>14  
 BEGIN
			   select @SQLURUN+=' 
			 LEFT JOIN (SELECT VariationCode as VariationCode1 ,variationvaluelanguage.Name as VariationDescription1,Variationvalue.VariationValueID from variationvalue with (nolock)
						INNER JOIN variationvaluelanguage with (nolock) on Variationvalue.VariationValueID=variationvaluelanguage.VariationValueID AND languagecode='''+CAST(@LanguageCode AS NVARCHAR(10))+''' 	)as tbl1 on tbl1.VariationvalueID=PROVACART.VariationValueID1 
						LEFT JOIN (SELECT VariationCode as VariationCode2,variationvaluelanguage.Name as VariationDescription2,Variationvalue.VariationValueID from variationvalue with (nolock)
						INNER JOIN variationvaluelanguage with (nolock) on Variationvalue.VariationValueID=variationvaluelanguage.VariationValueID AND languagecode='''+CAST(@LanguageCode AS NVARCHAR(10))+''' 
						)as tbl2 on tbl2.VariationvalueID=PROVACART.VariationValueID2
			 '	
END

if(@Trantype=24)
begin

 if @SearchText is not null
	begin
		/* [SQLi] Arama metni SQL'e gömülmüyor; @p_SearchText parametresi ile LIKE yapılıyor */
		select @SQLURUN+='	
			where
				(ProductCode like N''%'' + @p_SearchText + N''%''
				or ProductName like N''%'' + @p_SearchText + N''%''
				or barcode like N''%'' + @p_SearchText + N''%'')
		'
		if @DBName in ('b2bpenti')
		begin
			select @SQLURUN+='
			and barcode in (select Barcode from b2bpentist..productvariation (nolock) where Barcode is not null)
			'
		end
	end

SELECT @SQLURUN+= '  
 order by  CartID desc  '

 IF @Trantype=24
			BEGIN
			 /*Sepet ürünlerini Kategorilere göre grupla*/
			  if @ParameterOrder&power(2,13)=  POWER(2,13) 
			    select @SQLURUN+='	
			 , CategoryID, ProductCode '
			
			END
if(@Page<>0)
begin
if @Page<>1
	begin
		set @RowStartIndex=@RowEndIndex*@Page-19
	end
SELECT @SQLURUN+= '  OFFSET ' + CAST(@RowStartIndex AS NVARCHAR) + '-1 ROWS
        FETCH NEXT (' + CAST(@RowEndIndex AS NVARCHAR) + ') ROWS ONLY '


end
end


			if(@Trantype=14 and @24To14=1 and  @ParameterCompany&power(2,9)=power(2,9))
			begin
			SET @SQLURUN+= ' update CartDetail set CartTotalTemp = @CartTotal where CustomerID= ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' '
			end

if(@Trantype)=14 /* and 1=2 */
begin
if  isnull(@ShippingCompanyID,0)<>0 /* ferit yazdı */

begin

set @SQLURUN +='





    DECLARE @T TABLE
    (
        SortNo INT,
        ID INT,
        ShippingCompany NVARCHAR(2000),
        FreeShippingMinPrice DECIMAL(18,6),
        IsWarehousePickup BIT,
        ShippingPrice DECIMAL(18,6),
        CurrencyToken NVARCHAR(100)
    )

    INSERT INTO @T
    EXEC _ShopproMain.dbo._ProcCargo
        @DBName = N'''+@DBName+''',
        @Trantype = 1,
        @Price = @CartTotal,
        @ShippingCompanyID = '+CAST(@ShippingCompanyID AS NVARCHAR(50)) + ',
        @CurrencyID = '+cast(@CurrencyID as nvarchar)+',
        @AddressID = '+CAST(@DeliveryCustomerAddressID AS NVARCHAR(50)) + ',
        @CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''',
        @LanguageCode = ''TR''

    SELECT @ShippingTotal = ShippingPrice FROM @T

    

'


end
end

			IF @Trantype=14 and @24To14=0 /* ferit yoruma aldı yeni yapıda. çalışması gerekirse incelenecek */
			BEGIN

			/*
			mustafa
			confluence linki : https://b2bstore.atlassian.net/wiki/spaces/production/pages/770015233/18+09+2025+_FrontProcCart
			jira linki : https://b2bstore.atlassian.net/jira/software/projects/SQL/boards/69?selectedIssue=SQL-33
			*/

			SET @SQLURUN+= ' 
			select Cast(@CartTotal 
			/* / (1-@PosManagementRatio/100) */ 
			'
			IF 1=1 and (@DBName='work1' or @DBName='b2braedox')
				SET @SQLURUN+= ' 
				* (1 + iif(@CartTotal > isnull(@RatioLimit,0),0,@PosManagementRatio) / 100)
				'
			ELSE
				SET @SQLURUN+= ' 
				* (1 + @PosManagementRatio / 100)
				'
			SET @SQLURUN+= ' 
			* ( 1- isnull(@PosManagementRatioDiscount,0)/100) as decimal(18,2))    as CartTotal,cast(@ShippingTotal as decimal(18,2)) as ShippingTotal,	@PosCurrencyCodeChanged as CurrencyCodeChanged  ,@PosCurrencyTokenChanged as  CurrencyTokenChanged
			'

			END
			ELSE
			
			

 if @ParameterOrder&power(2,13)=  POWER(2,13) /* and  @Trantype=14 */
 BEGIN
		select @SQLURUN+='
			select '
			/*-Sepet ürünlerini Kategorilere göre grupla*/
		   if @ParameterOrder&power(2,13)=  POWER(2,13)  
		    select @SQLURUN+='	
			  PROVACART.CategoryID,
			  PROVACART.CurrencyToken,
  PROVACART.CategoryName, '
	    select @SQLURUN+='	
  sum(  CAST(FixedPurchaseCount * Quantity * Price * (1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100) * (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100)* (1 - PromotionDiscount / 100)* (1 - @PaymentDiscount / 100) / ((iIF(@NoTax = 1, 0, TaxRatio) + 100) / 100)'

  select @SQLURUN+=' 
  AS decimal(36, 2))+CAST(FixedPurchaseCount * Quantity * Price * (1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100) * (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100)* (1 - PromotionDiscount / 100)* (1 - @PaymentDiscount / 100) / ((iIF(@NoTax = 1, 0, TaxRatio) + 100) / 100) * (TaxRatio) / 100 '
  

  /* sum(#PROVACART.Quantity) as Quantity, */
  /* count(*) as ProductQuantity, */
   select @SQLURUN+='
  AS decimal(36, 2))) AS GeneralTotal,
sum(PROVACART.Quantity) as ProductQuantity,
count(*) as Quantity'

SELECT @SQLURUN += @provacart


select @SQLURUN+=' group by CurrencyToken
 

 '
 /*Sepet ürünlerini Kategorilere göre grupla*/
   if @ParameterOrder&power(2,13)=  POWER(2,13) 
 	select @SQLURUN+=',PROVACART.CategoryID, PROVACART.CategoryName
	Order by CategoryID

			'

			
	
END

print 'ilk sorgu'



/* [SQLi] exec() yerine sp_executesql: arama metni parametre olarak gönderilir */
DECLARE @p_SearchTextVal NVARCHAR(150) = CAST(@SearchText AS NVARCHAR(150))
EXEC sp_executesql @SQLURUN, N'@p_SearchText NVARCHAR(150)', @p_SearchText = @p_SearchTextVal
/* select (@SQLURUN) */
print '@SQLURUNü execledi'

IF @Trantype = 24
BEGIN
    /* Kategori tablosu dönmediyse (ParameterOrder & 2^13 kapalı) Tables[1] kaymasın diye boş tablo dön */
    IF @ParameterOrder & POWER(2,13) <> POWER(2,13)
    BEGIN
        SELECT null WHERE 1 = 0
    END

	IF @DBName='b2bemooptik'
	BEGIN
    /* Tables[2]: sepetteki tüm ürünlerin CurrencyID / CurrencyToken listesi (paging'den bağımsız) */
    DECLARE @SQLCurrency NVARCHAR(MAX)
    SET @SQLCurrency = '
    USE ' + QUOTENAME(@DBName) + ';
    SELECT
        Currency.CurrencyID,
        Currency.CurrencyToken
    FROM CartDetail WITH (NOLOCK)
    INNER JOIN Product  WITH (NOLOCK) ON Product.ProductID = CartDetail.ProductID
                                     AND Product.Deleted = 0
                                     AND Product.Active  = 1
    INNER JOIN Price    WITH (NOLOCK) ON Price.PriceID = CartDetail.PriceID
    INNER JOIN Currency WITH (NOLOCK) ON Currency.CurrencyID = Price.CurrencyID
    WHERE ISNULL(CartDetail.CartType, 0) = ' + CAST(ISNULL(@CartType, 0) AS NVARCHAR(100)) + '
      AND ISNULL(CartDetail.OrderID, 0) = 0 '
    IF @ParameterCustomer = POWER(2, 8)
        SET @SQLCurrency += ' AND CartDetail.CompanyID = ''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' '
    ELSE
    BEGIN
        SET @SQLCurrency += ' AND CartDetail.CustomerID = ''' + CAST(@CustomerID AS NVARCHAR(50)) + ''' '
        IF (@DBName = 'b2bmaspar' OR @DBName = 'demo3') AND @UserAccountID IS NOT NULL
            SET @SQLCurrency += ' AND CartDetail.UserAccountID = ''' + CAST(@UserAccountID AS NVARCHAR(50)) + ''' '
    END
    SET @SQLCurrency += '
    GROUP BY Currency.CurrencyID, Currency.CurrencyToken
    ORDER BY Currency.CurrencyID '
    EXEC sp_executesql @SQLCurrency

	END
	ELSE
		SELECT null WHERE 1 = 0
END

	END
	if(@Trantype=240)
begin


/* BEGIN sepet bazlı palete göre promosyon var mı*/
 select @SQLURUN+='
DECLARE @TotalPalletQty decimal(18, 2)
DECLARE @PalletDiscount decimal(18, 2)

IF exists (select top 1 PromotionTypeID from Promotions where PromotionTypeID=3 and Promotions.Active=1) /*sepet bazlı palete göre promosyon var mı*/
BEGIN	
	IF (''' + cast(@ParameterCompany as nvarchar(10)) + ''' & 4096 = 4096) /* firma promosyon kullansın işaretliyse */
	BEGIN
		/* Calculate total pallet quantity for the cart */
		SELECT @TotalPalletQty = SUM(cd.quantity / IIF(ISNULL(p.palletQuantity, 0)=0, 1, p.palletQuantity))
		FROM cartdetail cd
		JOIN product p ON p.productId = cd.productId
		WHERE cd.customerId = ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
		  AND isnull(cd.CartType, 0) = 0
		  AND isnull(cd.OrderID, 0) = 0

		/* Get discount from the PalletDiscountTier table dynamically */
		SELECT TOP 1 @PalletDiscount = PromotionDetail.PromotionValue
		FROM PromotionDetail
		inner join Promotions on PromotionDetail.PromotionID=Promotions.PromotionID
		WHERE @TotalPalletQty >= MinQuantity
		  AND (@TotalPalletQty <= MaxQuantity OR MaxQuantity IS NULL)


		/* Default to 0 if no tier found */
		SET @PalletDiscount = ISNULL(@PalletDiscount, 0);
		update CartDetail set PromotionDiscount=@PalletDiscount where customerId= ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''	
	END
	ELSE
		update CartDetail set PromotionDiscount=0 where customerId= ''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
END
'
/*END sepet bazlı palete göre promosyon var mı*/
select @SQLURUN+=' select  '

if @ParameterCustomer&4=4
		begin
		 select @SQLURUN+=' 0 as GeneralTotal'
		end
		else 
	begin
	
	BEGIN
	
		 select @SQLURUN+='
		isnull(	sum( cast(isnull(Quantity*ActualPrice* ExchangePrice /isnull(@Saleprice,1) *' + CAST(@ExtraIncreaseRate AS NVARCHAR(10)) +',0) '


			  select @SQLURUN+='
			 AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))),0) as GeneralTotal '
END
		end

/*

mustafa

jira linki : https://b2bstore.atlassian.net/browse/SQL-8

confluence linki : https://b2bstore.atlassian.net/wiki/spaces/production/pages/656408654/05+06+2025+_FrontProcCart

*/

		 select @SQLURUN+='	
		 ,
	COUNT(Active) ' 


/*SELECT @SQLURUN += @provacart
 */
	
	
	select @SQLURUN+='
	 as CartQuantityAll, 
				count(Active) as CartQuantity,'
				

/*
	mustafa

	Ankafood için yapılan sepette koli adedi göstermesi için konuldu
	*/


begin
select @SQLURUN+=' isnull( sum(Quantity) ,0) '
end
 select @SQLURUN+=' as ProductQuantity,'
		BEGIN
		select @SQLURUN+='
				isnull( sum( cast(isnull(Price * Cast(Quantity*(1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100)* (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100)* (1 - PromotionDiscount / 100)*iif(BrandRatio=0,1,BrandRatio) as decimal(18,6)),0) AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))),0)
			as SubTotalPrice,
				isnull(Sum( cast(isnull(Price * 	Cast(Quantity*(1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100)* (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100)* (1 - PromotionDiscount / 100)*iif(BrandRatio=0,1,BrandRatio) *(TaxRatio)/100 as decimal(18,6)),0) AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))),0)
			as SubTaxPrice,'
		END
		select @SQLURUN+=' 
			isnull( sum(CAST(ISNULL(ProductWeight,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))* isnull(Quantity,0)),0) as WeightTotal,

			 isnull(sum(CAST(ISNULL(ProductVolume,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))* isnull(Quantity,0)),0) as VolumeTotal,
			 @CurrencyTokenChanged CurrencyToken
			 '
			 DECLARE @CurrencyFilterCD NVARCHAR(500) = ''
             IF ISNULL(@CurrencyIDFilter,0) <> 0
				SET @CurrencyFilterCD = ' AND cd.PriceID IN (SELECT PriceID FROM Price (nolock) WHERE CurrencyID = ' + CAST(@CurrencyIDFilter AS NVARCHAR(10)) + ') '

			 select @SQLURUN+=', 
				(SELECT SUM(cd.quantity / IIF(ISNULL(p.palletQuantity,0)=0,1,p.palletQuantity))
					FROM cartdetail cd
					JOIN product p ON p.productId = cd.productId
					WHERE cd. customerId=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''' + @CurrencyFilterCD + ') AS TotalPalletQuantity
			 '
			 
			 select @SQLURUN+=', 
				(SELECT SUM(isnull(p.shippingCost,0))
					FROM cartdetail cd
					JOIN product p ON p.productId = cd.productId
					WHERE cd. customerId=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''' + @CurrencyFilterCD + ') AS TotalProductCargo
			 '

SELECT @SQLURUN += @provacart



			
select @SQLURUN+=' 

where isnull(Active,1)=1'

	/* select @SQLURUN */
	/* [SQLi] belgelenmemiş sp_sqlexec yerine sp_executesql */
	EXEC sp_executesql @SQLURUN
	
	print 'ikinci sorgu'
end


/* TRANTYPE 36: Sepet satırını (veya CartDetailID boşsa müşterinin tüm sepetini) aktif/pasif yapar.
   Sonuç seti yok. ParamSQL bu tipte gereksiz çalışıyor (yukarıdaki nota bakın). */
IF @Trantype=36
BEGIN		
	/* [SQLi] @CartDetailID yukarıda yalnızca rakam içerecek şekilde doğrulandı */
	SET @SQL1 = '
		USE ' + QUOTENAME(@DBName) + '
	'
	SET @SQL1 +='
		UPDATE CartDetail SET Active=''' + CAST(@Active AS NVARCHAR(50)) + '''
	'
	SET @SQL1 +='
		WHERE
	'
	IF (isnull(@CartDetailID,0) <> 0)
		SET @SQL1 +='
			ID=''' + CAST(@CartDetailID AS NVARCHAR(50)) + ''' AND
		'
	SET @SQL1 +='
		CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''
	'

	EXEC SP_EXECUTESQL @SQL1
	/* select @SQL1 */
	
END



/* TRANTYPE 37: Müşterinin sepetinden verilen varyasyon ve teslimat adresi (presales) satırlarını siler. */
IF @Trantype = 37
	BEGIN
		SET @SQL1 = 
		'
		use '+QUOTENAME(@DBName)+';

		delete
		from CartDetail
		where
			ID in 
				(
					select
						ID
					from
						CartDetail (nolock)
					where
						ProductVariationID ='''+CAST(isnull(@ProductVariationID,0) AS NVARCHAR)+'''
						and CustomerAddressID ='''+CAST(isnull(@CustomerAddressID,0) AS NVARCHAR)+'''
				)
			AND CustomerID ='''+ CAST(@CustomerID AS NVARCHAR(50))+'''
		'
		EXEC SP_EXECUTESQL @SQL1
	/* select @SQL1 */
	END

	/* TRANTYPE 38: Müşterinin tüm sepet satırlarına SpecialDiscount4=100 yazar (tamamen indirim).
	   Kritik işlem; çağıran katmanda yetki kontrolü olmalı. */
	IF @Trantype = 38
	BEGIN
		SET @SQL1 = 
		'
		use '+QUOTENAME(@DBName)+';

		update CartDetail
		set SpecialDiscount4=100
		where CustomerID ='''+ CAST(@CustomerID AS NVARCHAR(50))+'''
		'
		EXEC SP_EXECUTESQL @SQL1
	/* select @SQL1 */
	END

	
/* Eski (yorum satırındaki) Trantype 35 sürümü kaldırıldı; aktif sürüm aşağıdadır. */

/* TRANTYPE 35: Kupon uygulama. Kupon var mı, aktif mi, tarih, kullanım limiti (genel veya firma bazlı),
   sepet alt limiti ve marka/kategori/ürün kısıtı kontrol edilir. Kullanım sayacı transaction içinde artırılır,
   indirim CartDetail.SpecialDiscount6'ya eklenir (en fazla 100). Tamamen parametreli.
   Dönen: Error veya Result, Error, CouponCode, CouponID, CouponChangeID, CouponValue, AppliedDiscountRate. */
IF @TranType = 35
BEGIN
    SELECT @SQL0a = CAST(N'' AS NVARCHAR(MAX)) + N'
    USE ' + QUOTENAME(@DBName) + N';
    SET XACT_ABORT ON;

    DECLARE @CouponID            INT,
            @CouponValue         DECIMAL(18,4),
            @CouponChangeID      INT,
            @Active              BIT,
            @CouponStartDate     DATETIME,
            @CouponEndDate       DATETIME,
            @CouponMaxUsage      INT,
            @LowerLimitOfCoupons DECIMAL(18,4),
            @IsPerCompany        BIT = 0,
            @Usage               INT,
            @DiscountRate        DECIMAL(18,4),
            @HasRestriction      BIT = 0,
            @Found               BIT = 0;

    DECLARE @CouponProducts TABLE (ProductID INT PRIMARY KEY);

    SELECT TOP 1
           @CouponID            = c.CouponID,
           @CouponValue         = c.CouponValue,
           @CouponChangeID      = c.CouponChangeID,
           @Active              = c.Active,
           @CouponStartDate     = c.CouponStartDate,
           @CouponEndDate       = c.CouponEndDate,
           @CouponMaxUsage      = c.CouponMaxUsage,
           @LowerLimitOfCoupons = c.LowerLimitOfCoupons,
           @IsPerCompany        = ISNULL(c.IsCouponMaxUsagePerCompany, 0),
           @Usage               = ISNULL(cc.Usage, 0),
           @Found               = 1
    FROM CouponCode cc WITH (NOLOCK)
    INNER JOIN Coupon c WITH (NOLOCK) ON c.CouponID = cc.CouponID
    WHERE cc.CouponCode = @CouponCode;

    /* Kupon var mı? */
    IF @Found = 0
    BEGIN
        SELECT N''Kupon kodu bulunamadı.'' AS Error;
        RETURN;
    END

    /* Aktiflik kontrolü */
    IF ISNULL(@Active, 0) = 0
    BEGIN
        SELECT N''Kupon aktif değil.'' AS Error;
        RETURN;
    END

    /* Tarih aralığı kontrolü */
    IF @CouponStartDate IS NOT NULL AND GETDATE() < @CouponStartDate
    BEGIN
        SELECT N''Kupon henüz kullanıma başlamadı.'' AS Error;
        RETURN;
    END

    IF @CouponEndDate IS NOT NULL AND GETDATE() > @CouponEndDate
    BEGIN
        SELECT N''Kuponun kullanım süresi dolmuş.'' AS Error;
        RETURN;
    END

    /* Firma bazlı kullanımda sayaç CouponCodeCompany tablosundan okunur */
    IF @IsPerCompany = 1
    BEGIN
        IF @CompanyID IS NULL
        BEGIN
            SELECT N''Firma bilgisi gönderilmedi.'' AS Error;
            RETURN;
        END

        SET @Usage = 0;   /* Kayıt yoksa ilk kullanım */

        SELECT TOP 1 @Usage = ISNULL(Usage, 0)
        FROM CouponCodeCompany WITH (NOLOCK)
        WHERE CouponCode = @CouponCode
          AND CompanyID  = @CompanyID;
    END

    /* Kullanım limiti kontrolü */
    IF @CouponMaxUsage IS NOT NULL AND @Usage >= @CouponMaxUsage
    BEGIN
        SELECT N''Kupon kullanım limiti dolmuş.'' AS Error;
        RETURN;
    END

    /* Sepet alt limiti kontrolü */
    IF @LowerLimitOfCoupons IS NOT NULL AND ISNULL(@TotalPrice, 0) < @LowerLimitOfCoupons
    BEGIN
        SELECT N''Kupon kullanımı için sepet tutarı en az ''
               + CONVERT(NVARCHAR(30), CAST(@LowerLimitOfCoupons AS DECIMAL(18,2)))
               + N'' olmalıdır.'' AS Error;
        RETURN;
    END

    /* Değer kontrolü */
    IF ISNULL(@CouponValue, 0) <= 0
    BEGIN
        SELECT N''Kupon değeri geçersiz.'' AS Error;
        RETURN;
    END

    /* Kupon marka / kategori / ürün kısıtı var mı? */
    IF EXISTS (SELECT 1 FROM CouponBrand    WITH (NOLOCK) WHERE CouponID = @CouponID)
       OR EXISTS (SELECT 1 FROM CouponCategory WITH (NOLOCK) WHERE CouponID = @CouponID)
       OR EXISTS (SELECT 1 FROM CouponProduct  WITH (NOLOCK) WHERE CouponID = @CouponID)
        SET @HasRestriction = 1;

    IF @HasRestriction = 1
    BEGIN
        /* Kuponun geçerli olduğu ürünler (UNION tekrarları eler) */
        INSERT INTO @CouponProducts (ProductID)
        SELECT p.ProductID
        FROM CouponBrand cb WITH (NOLOCK)
        INNER JOIN Product p WITH (NOLOCK) ON p.BrandID = cb.BrandID
        WHERE cb.CouponID = @CouponID

        UNION

        SELECT pc.ProductID
        FROM CouponCategory cc2 WITH (NOLOCK)
        INNER JOIN ProductCategory pc WITH (NOLOCK) ON pc.CategoryID = cc2.CategoryID
        WHERE cc2.CouponID = @CouponID

        UNION

        SELECT cp.ProductID
        FROM CouponProduct cp WITH (NOLOCK)
        WHERE cp.CouponID = @CouponID;

        /* Sepette kuponla eşleşen ürün var mı? */
        IF NOT EXISTS (SELECT 1
                       FROM CartDetail cd WITH (NOLOCK)
                       INNER JOIN @CouponProducts cpl ON cpl.ProductID = cd.ProductID
                       WHERE cd.CustomerID = @CustomerID)
        BEGIN
            SELECT N''Sepetinizde bu kuponun geçerli olduğu ürün bulunmuyor.'' AS Error;
            RETURN;
        END
    END

    /* İndirim oranı hesaplama */
    IF @CouponChangeID = 1          /* Yüzde değer -> direkt uygula */
    BEGIN
        SET @DiscountRate = @CouponValue;
    END
    ELSE IF @CouponChangeID = 2     /* Sabit değer -> yüzdeye çevir */
    BEGIN
        IF ISNULL(@TotalPrice, 0) <= 0
        BEGIN
            SELECT N''Toplam tutar geçersiz.'' AS Error;
            RETURN;
        END

        SET @DiscountRate = (@CouponValue / @TotalPrice) * 100;
    END
    ELSE
    BEGIN
        SELECT N''Kupon değer tipi geçersiz.'' AS Error;
        RETURN;
    END

    /* Max 100 sınırı */
    IF @DiscountRate > 100
        SET @DiscountRate = 100;

    BEGIN TRAN;

        IF @IsPerCompany = 1
        BEGIN
            /* Firma bazlı sayaç: kayıt varsa limit dahilinde artır, yoksa ekle */
            IF EXISTS (SELECT 1
                       FROM CouponCodeCompany WITH (UPDLOCK, HOLDLOCK)
                       WHERE CouponCode = @CouponCode
                         AND CompanyID  = @CompanyID)
            BEGIN
                UPDATE CouponCodeCompany
                SET Usage = ISNULL(Usage, 0) + 1
                WHERE CouponCode = @CouponCode
                  AND CompanyID  = @CompanyID
                  AND (@CouponMaxUsage IS NULL OR ISNULL(Usage, 0) < @CouponMaxUsage);

                IF @@ROWCOUNT = 0
                BEGIN
                    ROLLBACK TRAN;
                    SELECT N''Kupon kullanım limiti dolmuş.'' AS Error;
                    RETURN;
                END
            END
            ELSE
            BEGIN
                INSERT INTO CouponCodeCompany (CouponCode, Usage, CompanyID)
                VALUES (@CouponCode, 1, @CompanyID);
            END
        END
        ELSE
        BEGIN
            /* Genel sayaç: limit aşılmıyorsa artır (ilk değer NULL) */
            UPDATE CouponCode
            SET Usage = ISNULL(Usage, 0) + 1
            WHERE CouponID = @CouponID
              AND CouponCode = @CouponCode
              AND (@CouponMaxUsage IS NULL OR ISNULL(Usage, 0) < @CouponMaxUsage);

            IF @@ROWCOUNT = 0
            BEGIN
                ROLLBACK TRAN;
                SELECT N''Kupon kullanım limiti dolmuş.'' AS Error;
                RETURN;
            END
        END

        /* Mevcut SpecialDiscount6 korunur, kupon indirimi üzerine eklenir (max 100) */
        /* Kısıt yoksa tüm sepete, varsa sadece eşleşen ürünlere uygulanır */
        UPDATE cd
        SET SpecialDiscount6 = CASE
                                   WHEN ISNULL(cd.SpecialDiscount6, 0) + @DiscountRate > 100 THEN 100
                                   ELSE ISNULL(cd.SpecialDiscount6, 0) + @DiscountRate
                               END
        FROM CartDetail cd
        WHERE cd.CustomerID = @CustomerID
          AND (@HasRestriction = 0
               OR EXISTS (SELECT 1 FROM @CouponProducts cpl WHERE cpl.ProductID = cd.ProductID));

    COMMIT TRAN;

    SELECT ''Success''          AS Result,
           NULL                 AS Error,
           @CouponCode          AS CouponCode,
           @CouponID            AS CouponID,
           @CouponChangeID      AS CouponChangeID,
           @CouponValue         AS CouponValue,
           @DiscountRate        AS AppliedDiscountRate;
    ';

    /* [SQLi] Kupon kodu orijinal uzunluğuyla (250) parametre olarak gönderilir */
    EXEC sp_executesql @SQL0a,
         N'@CouponCode NVARCHAR(250), @TotalPrice DECIMAL(18,4), @CustomerID UNIQUEIDENTIFIER, @CompanyID INT',
         @CouponCode = @CouponCode,
         @TotalPrice = @TotalPrice,
         @CustomerID = @CustomerID,
         @CompanyID  = @CompanyID;
END
GO
